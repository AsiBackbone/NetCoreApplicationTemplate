using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Http.Headers;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using OpenTelemetry;
using OpenTelemetry.Metrics;
using OpenTelemetry.Trace;
using ProjectTemplate.Web.Extensions;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Captures HTTP telemetry after SDK processing, without sending it to an external collector.
/// </summary>
public sealed class HttpTelemetryExportRegressionTests
{
    private const string _route = "/__ncat_telemetry_probe/{id}";
    private const string _pathSecret = "ncat-path-canary-745";
    private const string _querySecret = "ncat-query-canary-745";
    private const string _headerSecret = "ncat-header-canary-745";
    private const string _userAgentSecret = "ncat-useragent-canary-745";

    [Fact]
    public async Task HttpInstrumentation_ExportsSingleClientAndServerSpan_AndSafeMetricDimensions()
    {
        Capture capture = await CaptureHttpTelemetryAsync(TestContext.Current.CancellationToken);

        SpanSnapshot server = Assert.Single(capture.Spans, span => span.Kind == ActivityKind.Server);
        SpanSnapshot client = Assert.Single(capture.Spans, span => span.Kind == ActivityKind.Client);
        Assert.Equal(client.SpanId, server.ParentSpanId);
        Assert.Equal(_route, server.Tags["http.route"]);

        MetricSnapshot serverDuration = Assert.Single(capture.Metrics, metric =>
            metric.Name == "http.server.request.duration" &&
            metric.Tags.TryGetValue("http.route", out string? route) && route == _route);
        Assert.Equal(1L, serverDuration.Count);

        MetricSnapshot clientDuration = Assert.Single(capture.Metrics, metric =>
            metric.Name == "http.client.request.duration" &&
            metric.Tags.TryGetValue("server.port", out string? port) &&
            port == capture.Port.ToString(CultureInfo.InvariantCulture));
        Assert.Equal(1L, clientDuration.Count);

        foreach (MetricSnapshot metric in capture.Metrics.Where(metric =>
            (metric.Tags.TryGetValue("http.route", out string? route) && route == _route) ||
            (metric.Tags.TryGetValue("server.port", out string? port) &&
            port == capture.Port.ToString(CultureInfo.InvariantCulture))))
        {
            Assert.DoesNotContain("url.path", metric.Tags.Keys);
            Assert.DoesNotContain("url.query", metric.Tags.Keys);
            Assert.DoesNotContain("url.full", metric.Tags.Keys);
            AssertNoCanaries(metric.Tags.Values);
        }
    }

    [Fact]
    public async Task HttpInstrumentation_ExportedSpans_DoNotExposeRequestSecretsOrRawIdentifiers()
    {
        Capture capture = await CaptureHttpTelemetryAsync(TestContext.Current.CancellationToken);

        // This is an intentional release acceptance gate. If the current runtime or instrumentation
        // emits raw paths, this test must fail until the export boundary is appropriately minimized.
        Assert.Single(capture.Spans, span => span.Kind == ActivityKind.Server);
        Assert.Single(capture.Spans, span => span.Kind == ActivityKind.Client);

        foreach (SpanSnapshot span in capture.Spans)
        {
            AssertNoCanaries(span.Tags.Values.Append(span.Name).Concat(span.EventValues));
        }
    }

    private static void AssertNoCanaries(IEnumerable<string?> values)
    {
        foreach (string? value in values)
        {
            Assert.DoesNotContain(_pathSecret, value ?? string.Empty, StringComparison.Ordinal);
            Assert.DoesNotContain(_querySecret, value ?? string.Empty, StringComparison.Ordinal);
            Assert.DoesNotContain(_headerSecret, value ?? string.Empty, StringComparison.Ordinal);
            Assert.DoesNotContain(_userAgentSecret, value ?? string.Empty, StringComparison.Ordinal);
        }
    }

    private static async Task<Capture> CaptureHttpTelemetryAsync(CancellationToken cancellationToken)
    {
        SpanExporter spanExporter = new();
        MetricExporter metricExporter = new();
        WebApplicationBuilder builder = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            EnvironmentName = "Testing",
            Args = []
        });
        _ = builder.WebHost.ConfigureKestrel(options => options.Listen(IPAddress.Loopback, 0));
        builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ProjectTemplate:OpenTelemetry:Enabled"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableTracing"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableMetrics"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableAspNetCoreInstrumentation"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableHttpClientInstrumentation"] = "true",
            ["ProjectTemplate:OpenTelemetry:Otlp:Enabled"] = "false"
        });
        _ = builder.Services.AddApplicationOpenTelemetry(builder.Configuration, builder.Environment);
        _ = builder.Services.AddOpenTelemetry()
            .WithTracing(tracing => tracing.AddProcessor(new SimpleActivityExportProcessor(spanExporter)))
            .WithMetrics(metrics => metrics.AddReader(new BaseExportingMetricReader(metricExporter)));

        await using WebApplication app = builder.Build();
        _ = app.MapGet(_route, () => Results.NoContent());
        await app.StartAsync(cancellationToken);

        Uri address = new(app.Urls.Single());
        using HttpClient client = new(new SocketsHttpHandler { UseProxy = false, AllowAutoRedirect = false })
        {
            BaseAddress = address,
            Timeout = TimeSpan.FromSeconds(15)
        };
        using Activity parent = new Activity("NCAT telemetry regression probe")
            .SetIdFormat(ActivityIdFormat.W3C)
            .SetParentId(ActivityTraceId.CreateRandom(), ActivitySpanId.CreateRandom(), ActivityTraceFlags.Recorded)
            .Start();
        using HttpRequestMessage request = new(HttpMethod.Get, $"/__ncat_telemetry_probe/{_pathSecret}?token={_querySecret}");
        request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", _headerSecret);
        request.Headers.UserAgent.ParseAdd(_userAgentSecret);
        using HttpResponseMessage response = await client.SendAsync(request, cancellationToken);
        Assert.Equal(HttpStatusCode.NoContent, response.StatusCode);

        // Stop the listener before flushing so the server request activity and duration measurement
        // have finished even if the client received its response before Kestrel completed the request.
        await app.StopAsync(cancellationToken);
        Assert.True(app.Services.GetRequiredService<TracerProvider>().ForceFlush(10000));
        Assert.True(app.Services.GetRequiredService<MeterProvider>().ForceFlush(10000));

        return new Capture(
            address.Port,
            [.. spanExporter.Items.Where(span => span.TraceId == parent.TraceId)],
            [.. metricExporter.Items]);
    }

    private static Dictionary<string, string?> SnapshotTags(IEnumerable<KeyValuePair<string, object?>> tags)
    {
        Dictionary<string, string?> snapshot = [with(StringComparer.Ordinal)];
        foreach (KeyValuePair<string, object?> tag in tags)
        {
            snapshot[tag.Key] = FormatTagValue(tag.Value);
        }

        return snapshot;
    }

    private static string? FormatTagValue(object? value)
    {
        return value is Array array
        ? string.Join(",", array.Cast<object?>().Select(item => Convert.ToString(item, CultureInfo.InvariantCulture)))
        : Convert.ToString(value, CultureInfo.InvariantCulture);
    }

    private sealed record Capture(int Port, SpanSnapshot[] Spans, MetricSnapshot[] Metrics);

    private sealed record SpanSnapshot(
        ActivityTraceId TraceId,
        ActivitySpanId SpanId,
        ActivitySpanId ParentSpanId,
        ActivityKind Kind,
        string Name,
        Dictionary<string, string?> Tags,
        string?[] EventValues);

    private sealed record MetricSnapshot(string Name, Dictionary<string, string?> Tags, long Count);

    private sealed class SpanExporter : BaseExporter<Activity>
    {
        internal ConcurrentQueue<SpanSnapshot> Items { get; } = new();

        public override ExportResult Export(in Batch<Activity> batch)
        {
            foreach (Activity activity in batch)
            {
                Items.Enqueue(new SpanSnapshot(
                    activity.TraceId,
                    activity.SpanId,
                    activity.ParentSpanId,
                    activity.Kind,
                    activity.DisplayName,
                    SnapshotTags(activity.TagObjects),
                    [.. activity.Events.SelectMany(activityEvent =>
                        activityEvent.Tags.Select(tag => FormatTagValue(tag.Value)).Prepend(activityEvent.Name))]));
            }

            return ExportResult.Success;
        }
    }

    private sealed class MetricExporter : BaseExporter<Metric>
    {
        internal ConcurrentQueue<MetricSnapshot> Items { get; } = new();

        public override ExportResult Export(in Batch<Metric> batch)
        {
            foreach (Metric metric in batch)
            {
                if (metric.Name is not ("http.server.request.duration" or "http.client.request.duration"))
                {
                    continue;
                }

                foreach (ref readonly MetricPoint point in metric.GetMetricPoints())
                {
                    Dictionary<string, string?> tags = [with(StringComparer.Ordinal)];
                    foreach (KeyValuePair<string, object?> tag in point.Tags)
                    {
                        tags[tag.Key] = FormatTagValue(tag.Value);
                    }

                    Items.Enqueue(new MetricSnapshot(metric.Name, tags, point.GetHistogramCount()));
                }
            }

            return ExportResult.Success;
        }
    }
}
