using System.Buffers.Binary;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.Globalization;
using System.IO.Compression;
using System.Net;
using System.Net.Http.Headers;
using System.Text;
using Microsoft.AspNetCore.Builder;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using OpenTelemetry.Metrics;
using OpenTelemetry.Trace;
using ProjectTemplate.Web.Extensions;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Exercises the actual HTTP/Protobuf exporters against a disposable loopback receiver.
/// </summary>
public sealed class HttpOtlpWireRegressionTests
{
    private const string _route = "/__ncat_otlp_probe/{id}";
    private const string _canary = "ncat-wire-private-745";

    [Theory]
    [InlineData("")]
    [InlineData("/collector/v1/traces")]
    [InlineData("/collector/v1/metrics")]
    public async Task HttpOtlp_ExportsMinimizedTracesAndMetricsToSignalEndpoints(string configuredPath)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        timeout.CancelAfter(TimeSpan.FromSeconds(45));
        CancellationToken cancellationToken = timeout.Token;
        string prefix = configuredPath.Length == 0 ? string.Empty : "/collector";
        ConcurrentQueue<byte[]> traceBodies = new();
        ConcurrentQueue<byte[]> metricBodies = new();

        WebApplicationBuilder receiverBuilder = CreateLoopbackBuilder();
        await using WebApplication receiver = receiverBuilder.Build();
        _ = receiver.MapPost($"{prefix}/v1/traces", context => ReceiveAsync(context, traceBodies));
        _ = receiver.MapPost($"{prefix}/v1/metrics", context => ReceiveAsync(context, metricBodies));
        await receiver.StartAsync(cancellationToken);

        WebApplicationBuilder builder = CreateLoopbackBuilder();
        builder.Configuration.AddInMemoryCollection(new Dictionary<string, string?>
        {
            ["ProjectTemplate:OpenTelemetry:Enabled"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableTracing"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableMetrics"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableAspNetCoreInstrumentation"] = "true",
            ["ProjectTemplate:OpenTelemetry:EnableHttpClientInstrumentation"] = "true",
            ["ProjectTemplate:OpenTelemetry:Otlp:Enabled"] = "true",
            ["ProjectTemplate:OpenTelemetry:Otlp:Protocol"] = "HttpProtobuf",
            ["ProjectTemplate:OpenTelemetry:Otlp:Endpoint"] = receiver.Urls.Single().TrimEnd('/') + configuredPath
        });
        _ = builder.Services.AddApplicationOpenTelemetry(builder.Configuration, builder.Environment);

        await using WebApplication app = builder.Build();
        _ = app.MapGet(_route, (string id) => id.EndsWith("-error", StringComparison.Ordinal)
            ? Results.StatusCode(StatusCodes.Status503ServiceUnavailable)
            : Results.NoContent());
        await app.StartAsync(cancellationToken);
        Uri address = new(app.Urls.Single());
        using HttpClient client = new(new SocketsHttpHandler { UseProxy = false, AllowAutoRedirect = false })
        {
            BaseAddress = address,
            Timeout = TimeSpan.FromSeconds(15)
        };
        using Activity parent = new Activity("NCAT OTLP wire probe")
            .SetIdFormat(ActivityIdFormat.W3C)
            .SetParentId(ActivityTraceId.CreateRandom(), ActivitySpanId.CreateRandom(), ActivityTraceFlags.Recorded)
            .Start();
        foreach (string outcome in new[] { "success", "error" })
        {
            using HttpRequestMessage request = new(HttpMethod.Get,
                $"/__ncat_otlp_probe/{_canary}-path-{outcome}?token={_canary}-query");
            request.Headers.Authorization = new AuthenticationHeaderValue("Bearer", $"{_canary}-header");
            request.Headers.UserAgent.ParseAdd($"{_canary}-agent");
            using HttpResponseMessage response = await client.SendAsync(request, cancellationToken);
            Assert.Equal(outcome == "success" ? HttpStatusCode.NoContent : HttpStatusCode.ServiceUnavailable,
                response.StatusCode);
        }

        await app.StopAsync(cancellationToken);
        Assert.True(app.Services.GetRequiredService<TracerProvider>().ForceFlush(10000));
        Assert.True(app.Services.GetRequiredService<MeterProvider>().ForceFlush(10000));

        byte[][] traces = [.. traceBodies];
        byte[][] metrics = [.. metricBodies];
        Assert.NotEmpty(traces);
        Assert.NotEmpty(metrics);
        foreach (byte[] body in traces.Concat(metrics))
        {
            // Protobuf string values contain their UTF-8 bytes on the wire, including nested events,
            // resource attributes and exemplars. The receiver has already decompressed gzip, if used.
            Assert.DoesNotContain(_canary, Encoding.UTF8.GetString(body), StringComparison.Ordinal);
        }

        // OTLP resource spans (1) -> scope spans (2) -> spans (2).
        byte[] traceId = Convert.FromHexString(parent.TraceId.ToHexString());
        ReadOnlyMemory<byte>[] spans = [.. traces.SelectMany(body => Messages(body, 1))
            .SelectMany(resource => Messages(resource, 2))
            .SelectMany(scope => Messages(scope, 2))
            .Where(span => Bytes(span, 1).Span.SequenceEqual(traceId))];
        Assert.Equal(4, spans.Length);
        ReadOnlyMemory<byte>[] servers = [.. spans.Where(span => Number(span, 6) == 2)];
        ReadOnlyMemory<byte>[] clients = [.. spans.Where(span => Number(span, 6) == 3)];
        Assert.Equal(2, servers.Length);
        Assert.Equal(2, clients.Length);
        foreach (ReadOnlyMemory<byte> server in servers)
        {
            Assert.Single(clients, candidate => Bytes(candidate, 2).Span.SequenceEqual(Bytes(server, 4).Span));
            Assert.Equal(_route, Attributes(server, 9)["http.route"]);
        }
        Assert.Contains(servers, span => Attributes(span, 9).GetValueOrDefault("http.response.status_code") == "204");
        Assert.Contains(servers, span => Attributes(span, 9).GetValueOrDefault("http.response.status_code") == "503");
        foreach (ReadOnlyMemory<byte> span in spans)
        {
            AssertSafeDimensions(Attributes(span, 9));
        }

        // Cumulative metrics can be exported periodically; inspect the final flushed snapshot,
        // not a sum across snapshots. Resource metrics (1) -> scope metrics (2) -> metrics (2).
        ReadOnlyMemory<byte>[] exportedMetrics = [.. Messages(metrics[^1], 1)
            .SelectMany(resource => Messages(resource, 2))
            .SelectMany(scope => Messages(scope, 2))];
        AssertDurationCount(exportedMetrics, "http.server.request.duration", "http.route", _route);
        AssertDurationCount(exportedMetrics, "http.client.request.duration", "server.port",
            address.Port.ToString(CultureInfo.InvariantCulture));
    }

    private static WebApplicationBuilder CreateLoopbackBuilder()
    {
        WebApplicationBuilder builder = WebApplication.CreateBuilder(new WebApplicationOptions
        {
            EnvironmentName = "Testing",
            Args = []
        });
        _ = builder.WebHost.ConfigureKestrel(options => options.Listen(IPAddress.Loopback, 0));
        return builder;
    }

    private static async Task ReceiveAsync(HttpContext context, ConcurrentQueue<byte[]> bodies)
    {
        if (!string.Equals(context.Request.ContentType, "application/x-protobuf", StringComparison.OrdinalIgnoreCase))
        {
            context.Response.StatusCode = StatusCodes.Status415UnsupportedMediaType;
            return;
        }

        using MemoryStream buffer = new();
        string encoding = context.Request.Headers.ContentEncoding.ToString();
        if (string.Equals(encoding, "gzip", StringComparison.OrdinalIgnoreCase))
        {
            await using GZipStream gzip = new(context.Request.Body, CompressionMode.Decompress, leaveOpen: true);
            await gzip.CopyToAsync(buffer, context.RequestAborted);
        }
        else if (encoding.Length == 0 || string.Equals(encoding, "identity", StringComparison.OrdinalIgnoreCase))
        {
            await context.Request.Body.CopyToAsync(buffer, context.RequestAborted);
        }
        else
        {
            context.Response.StatusCode = StatusCodes.Status415UnsupportedMediaType;
            return;
        }

        bodies.Enqueue(buffer.ToArray());
        // The empty proto3 Export<signal>ServiceResponse is a successful response.
        await Results.Bytes([], "application/x-protobuf").ExecuteAsync(context);
    }

    private static void AssertDurationCount(ReadOnlyMemory<byte>[] metrics, string name, string key, string value)
    {
        // Metric.histogram = 9; Histogram.data_points = 1; point.attributes = 9; count = 4.
        ReadOnlyMemory<byte>[] points = [.. metrics.Where(metric => StringValue(metric, 1) == name)
            .SelectMany(metric => Messages(metric, 9))
            .SelectMany(histogram => Messages(histogram, 1))
            .Where(point => Attributes(point, 9).GetValueOrDefault(key) == value)];
        Assert.NotEmpty(points);
        Assert.Equal(2L, points.Sum(point => checked((long)Number(point, 4))));
        foreach (ReadOnlyMemory<byte> point in points)
        {
            AssertSafeDimensions(Attributes(point, 9));
        }
    }

    private static void AssertSafeDimensions(Dictionary<string, string> attributes)
    {
        foreach (string key in new[] { "url.path", "url.query", "url.full", "http.url", "http.target",
            "http.user_agent", "user_agent.original" })
        {
            Assert.DoesNotContain(key, attributes.Keys);
        }
    }

    // Minimal test-only protobuf reader for the stable OTLP fields above. No production parser or
    // dependency is introduced. Unknown fields are skipped according to their protobuf wire type.
    private static Dictionary<string, string> Attributes(ReadOnlyMemory<byte> message, int field)
    {
        Dictionary<string, string> result = [with(StringComparer.Ordinal)];
        foreach (ReadOnlyMemory<byte> item in Messages(message, field))
        {
            ReadOnlyMemory<byte> value = Bytes(item, 2);
            WireField[] fields = ReadFields(value);
            WireField? scalar = fields.Length == 0 ? null : fields[0];
            result.Add(StringValue(item, 1), scalar is { WireType: 2 } text
                ? Encoding.UTF8.GetString(text.Bytes.Span)
                : scalar?.Value.ToString(CultureInfo.InvariantCulture) ?? string.Empty);
        }

        return result;
    }

    private static IEnumerable<ReadOnlyMemory<byte>> Messages(ReadOnlyMemory<byte> message, int number)
    {
        return ReadFields(message).Where(field => field.Number == number && field.WireType == 2).Select(field => field.Bytes);
    }

    private static ReadOnlyMemory<byte> Bytes(ReadOnlyMemory<byte> message, int number)
    {
        return ReadFields(message).Single(field => field.Number == number && field.WireType == 2).Bytes;
    }

    private static string StringValue(ReadOnlyMemory<byte> message, int number)
    {
        return Encoding.UTF8.GetString(Bytes(message, number).Span);
    }

    private static ulong Number(ReadOnlyMemory<byte> message, int number)
    {
        return ReadFields(message).Single(field => field.Number == number).Value;
    }

    private static WireField[] ReadFields(ReadOnlyMemory<byte> message)
    {
        List<WireField> fields = [];
        int offset = 0;
        while (offset < message.Length)
        {
            ulong tag = ReadVarint(message.Span, ref offset);
            int number = checked((int)(tag >> 3));
            int wireType = (int)(tag & 7);
            ulong value = 0;
            ReadOnlyMemory<byte> bytes = default;
            switch (wireType)
            {
                case 0:
                    value = ReadVarint(message.Span, ref offset);
                    break;
                case 1:
                    value = BinaryPrimitives.ReadUInt64LittleEndian(message.Span[offset..]);
                    offset += 8;
                    break;
                case 2:
                    int length = checked((int)ReadVarint(message.Span, ref offset));
                    bytes = message.Slice(offset, length);
                    offset += length;
                    break;
                case 5:
                    value = BinaryPrimitives.ReadUInt32LittleEndian(message.Span[offset..]);
                    offset += 4;
                    break;
                default:
                    throw new InvalidDataException($"Unexpected protobuf wire type {wireType}.");
            }

            fields.Add(new WireField(number, wireType, bytes, value));
        }

        return [.. fields];
    }

    private static ulong ReadVarint(ReadOnlySpan<byte> bytes, ref int offset)
    {
        ulong value = 0;
        for (int shift = 0; shift < 64; shift += 7)
        {
            byte current = bytes[offset++];
            value |= (ulong)(current & 0x7f) << shift;
            if ((current & 0x80) == 0)
            {
                return value;
            }
        }

        throw new InvalidDataException("Invalid protobuf varint.");
    }

    private readonly record struct WireField(int Number, int WireType, ReadOnlyMemory<byte> Bytes, ulong Value);
}
