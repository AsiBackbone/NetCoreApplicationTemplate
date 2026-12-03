using System.Diagnostics;
using System.Reflection;
using OpenTelemetry;
using OpenTelemetry.Exporter;
using OpenTelemetry.Metrics;
using OpenTelemetry.Resources;
using OpenTelemetry.Trace;
using ProjectTemplate.Web.Options;

namespace ProjectTemplate.Web.Extensions;

/// <summary>
/// Provides extension methods to register OpenTelemetry services for the application.
/// </summary>
public static class OpenTelemetryServiceExtensions
{
    /// <summary>
    /// Adds baseline OpenTelemetry tracing and metrics support.
    /// </summary>
    /// <param name="services">The service collection to add OpenTelemetry services to.</param>
    /// <param name="configuration">The application configuration source.</param>
    /// <param name="environment">The current hosting environment.</param>
    /// <returns>The same service collection instance so calls can be chained.</returns>
    public static IServiceCollection AddApplicationOpenTelemetry(
        this IServiceCollection services,
        IConfiguration configuration,
        IHostEnvironment environment)
    {
        services
            .AddOptions<ApplicationOpenTelemetryOptions>()
            .Bind(configuration.GetSection(ApplicationOpenTelemetryOptions.SectionName))
            .Validate(options => !string.IsNullOrWhiteSpace(options.ServiceName),
                "ProjectTemplate:OpenTelemetry:ServiceName must not be empty.")
            .Validate(options => !options.Otlp.Enabled || Uri.TryCreate(options.Otlp.Endpoint, UriKind.Absolute, out _),
                "ProjectTemplate:OpenTelemetry:Otlp:Endpoint must be a valid absolute URI when OTLP export is enabled.")
            .ValidateOnStart();

        ApplicationOpenTelemetryOptions options = configuration
            .GetSection(ApplicationOpenTelemetryOptions.SectionName)
            .Get<ApplicationOpenTelemetryOptions>() ?? new ApplicationOpenTelemetryOptions();

        if (!options.Enabled)
        {
            return services;
        }

        string serviceVersion = ResolveServiceVersion(options);

        OpenTelemetryBuilder openTelemetryBuilder = services
            .AddOpenTelemetry()
            .ConfigureResource(resource => resource
                .AddService(
                    serviceName: options.ServiceName,
                    serviceVersion: serviceVersion)
                .AddAttributes(new Dictionary<string, object>
                {
                    ["deployment.environment.name"] = environment.EnvironmentName
                }));

        if (options.EnableTracing)
        {
            openTelemetryBuilder.WithTracing(tracing =>
            {
                if (options.EnableAspNetCoreInstrumentation)
                {
                    tracing.AddAspNetCoreInstrumentation();
                }

                if (options.EnableHttpClientInstrumentation)
                {
                    tracing.AddHttpClientInstrumentation();
                }

                // Minimize completed HTTP activities before any template trace exporter observes them.
                tracing.AddProcessor(new HttpTracePrivacyProcessor());

                if (options.Otlp.Enabled)
                {
                    tracing.AddOtlpExporter(exporterOptions => ConfigureSignalOtlpExporter(exporterOptions, options.Otlp, "traces"));
                }
            });
        }

        if (options.EnableMetrics)
        {
            openTelemetryBuilder.WithMetrics(metrics =>
            {
                if (options.EnableAspNetCoreInstrumentation)
                {
                    metrics.AddAspNetCoreInstrumentation();
                }

                if (options.EnableHttpClientInstrumentation)
                {
                    metrics.AddHttpClientInstrumentation();
                }

                if (options.Otlp.Enabled)
                {
                    metrics.AddOtlpExporter(exporterOptions => ConfigureSignalOtlpExporter(exporterOptions, options.Otlp, "metrics"));
                }
            });
        }

        return services;
    }

    /// <summary>
    /// Removes raw HTTP request identifiers before trace export while retaining route templates.
    /// </summary>
    private sealed class HttpTracePrivacyProcessor : BaseProcessor<Activity>
    {
        public override void OnEnd(Activity data)
        {
            if (data.Kind is not (ActivityKind.Server or ActivityKind.Client) ||
                (data.GetTagItem("http.request.method") is null && data.GetTagItem("http.method") is null))
            {
                return;
            }

            // Current and legacy HTTP semantic conventions can contain user-controlled values.
            _ = data.SetTag("url.path", null);
            _ = data.SetTag("url.query", null);
            _ = data.SetTag("url.full", null);
            _ = data.SetTag("http.url", null);
            _ = data.SetTag("http.target", null);
            _ = data.SetTag("user_agent.original", null);
            _ = data.SetTag("http.user_agent", null);
        }
    }

    private static void ConfigureOtlpExporter(
        OtlpExporterOptions exporterOptions,
        ApplicationOtlpExporterOptions options)
    {
        exporterOptions.Endpoint = new Uri(options.Endpoint);
        exporterOptions.Protocol = string.Equals(
            options.Protocol,
            "HttpProtobuf",
            StringComparison.OrdinalIgnoreCase)
            ? OtlpExportProtocol.HttpProtobuf
            : OtlpExportProtocol.Grpc;
    }

    private static void ConfigureSignalOtlpExporter(
        OtlpExporterOptions exporterOptions,
        ApplicationOtlpExporterOptions options,
        string signal)
    {
        ConfigureOtlpExporter(exporterOptions, options);
        if (exporterOptions.Protocol != OtlpExportProtocol.HttpProtobuf)
        {
            return;
        }

        // Signal-specific AddOtlpExporter registrations require the complete HTTP URL.
        // Interpret the shared configuration as a collector base URI, including any proxy prefix.
        UriBuilder endpoint = new(exporterOptions.Endpoint);
        string path = endpoint.Path.TrimEnd('/');
        if (path.EndsWith("/v1/traces", StringComparison.Ordinal))
        {
            path = path[..^"/v1/traces".Length];
        }
        else if (path.EndsWith("/v1/metrics", StringComparison.Ordinal))
        {
            path = path[..^"/v1/metrics".Length];
        }

        endpoint.Path = $"{path}/v1/{signal}";
        exporterOptions.Endpoint = endpoint.Uri;
    }

    private static string ResolveServiceVersion(ApplicationOpenTelemetryOptions options)
    {
        if (!string.IsNullOrWhiteSpace(options.ServiceVersion))
        {
            return options.ServiceVersion.Trim();
        }

        Assembly assembly = typeof(Program).Assembly;

        string? informationalVersion = assembly
            .GetCustomAttribute<AssemblyInformationalVersionAttribute>()
            ?.InformationalVersion;

        return !string.IsNullOrWhiteSpace(informationalVersion) ? informationalVersion : assembly.GetName().Version?.ToString() ?? "unknown";
    }
}
