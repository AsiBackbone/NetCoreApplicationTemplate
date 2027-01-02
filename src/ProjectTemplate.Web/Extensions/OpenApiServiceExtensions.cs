using System.Text.Json.Nodes;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc.ApiExplorer;
using Microsoft.AspNetCore.Mvc.Controllers;
using Microsoft.Extensions.Options;
using Microsoft.OpenApi;
using ProjectTemplate.Web.Authentication.Options;
using ProjectTemplate.Web.Controllers.Api;
using ProjectTemplate.Web.Options;

namespace ProjectTemplate.Web.Extensions;

/// <summary>
/// Registers native OpenAPI documents for the reviewed versioned API surface.
/// </summary>
public static class OpenApiServiceExtensions
{
    public static IServiceCollection AddApplicationOpenApi(
        this IServiceCollection services,
        IConfiguration configuration,
        IHostEnvironment environment)
    {
        ArgumentNullException.ThrowIfNull(services);
        ArgumentNullException.ThrowIfNull(configuration);
        ArgumentNullException.ThrowIfNull(environment);

        services.AddOptions<ApplicationOpenApiOptions>()
            .Bind(configuration.GetSection(ApplicationOpenApiOptions.SectionName))
            .Validate(options => !options.Enabled || environment.IsDevelopment() ||
                configuration.GetValue<bool>($"{ApplicationAuthenticationOptions.SectionName}:Enabled"),
                "OpenAPI exposure outside Development requires enabled application authentication.")
            .ValidateOnStart();

        // Keep the reviewed document names explicit; adding a supported API version requires reviewing its contract.
        RegisterDocument(services, "v1", "1.0");
        RegisterDocument(services, "v0.9", "0.9");
        return services;
    }

    private static void RegisterDocument(IServiceCollection services, string name, string version)
    {
        services.AddOpenApi(name, options =>
        {
            options.OpenApiVersion = OpenApiSpecVersion.OpenApi3_1;
            // Only explicitly versioned controller APIs are exported, not MVC UI, health or test-only endpoints.
            options.ShouldInclude = description =>
                description.GroupName == name &&
                description.ActionDescriptor is ControllerActionDescriptor controller &&
                controller.ControllerTypeInfo.Assembly == typeof(Program).Assembly &&
                controller.ControllerTypeInfo.Namespace == "ProjectTemplate.Web.Controllers.Api";
            options.AddDocumentTransformer((document, _, _) =>
            {
                document.Info.Version = version;
                // No request-derived host, scheme or proxy prefix is trusted as a contract server address.
                document.Servers = [];
                return Task.CompletedTask;
            });
            options.AddOperationTransformer((operation, context, _) =>
            {
                operation.Deprecated = context.Description.IsDeprecated;
                if (context.Description.ActionDescriptor is ControllerActionDescriptor controller &&
                    controller.ControllerTypeInfo.AsType() == typeof(ApplicationInformationController))
                {
                    ApplicationApiVersioningOptions versioning = context.ApplicationServices
                        .GetRequiredService<IOptions<ApplicationApiVersioningOptions>>().Value;
                    DescribeApplicationInformation(operation, context.Description, versioning, version);
                    ApplicationRateLimitingOptions rateLimiting = context.ApplicationServices
                        .GetRequiredService<IOptions<ApplicationRateLimitingOptions>>().Value;
                    if (rateLimiting.Enabled && rateLimiting.UseGlobalLimiter)
                    {
                        DescribeRateLimitResponse(operation);
                    }

                    ApplicationAuthenticationOptions authentication = context.ApplicationServices
                        .GetRequiredService<IOptions<ApplicationAuthenticationOptions>>().Value;
                    AuthorizationOptions authorization = context.ApplicationServices
                        .GetRequiredService<IOptions<AuthorizationOptions>>().Value;
                    if (authentication.Enabled && authorization.FallbackPolicy is not null)
                    {
                        string? cookieName = context.ApplicationServices
                            .GetRequiredService<IOptionsMonitor<CookieAuthenticationOptions>>()
                            .Get(CookieAuthenticationDefaults.AuthenticationScheme).Cookie.Name;
                        DescribeCookieAuthentication(operation, context.Document ??
                            throw new InvalidOperationException("OpenAPI document context is unavailable."),
                            cookieName ?? throw new InvalidOperationException("Authentication cookie name is unavailable."));
                    }
                }
                return Task.CompletedTask;
            });
        });
    }

    // The sample controller is the initial reviewed contract. Other controllers retain the native metadata;
    // their individual authorization policies and response contracts must be reviewed when added.
    private static void DescribeApplicationInformation(
        OpenApiOperation operation,
        ApiDescription description,
        ApplicationApiVersioningOptions versioning,
        string version)
    {
        bool headerRoute = string.Equals(description.RelativePath, "api/application-information", StringComparison.OrdinalIgnoreCase);
        operation.OperationId = $"getApplicationInformation_{version.Replace('.', '_')}_{(headerRoute ? "header" : "segment")}";

        if (versioning.EnableHeaderVersioning)
        {
            operation.Parameters ??= [];
            // Replace the explorer's generic header description with this document's version constraint.
            for (int index = operation.Parameters.Count - 1; index >= 0; index--)
            {
                if (operation.Parameters[index].In == ParameterLocation.Header &&
                    string.Equals(operation.Parameters[index].Name, versioning.HeaderName, StringComparison.OrdinalIgnoreCase))
                {
                    operation.Parameters.RemoveAt(index);
                }
            }

            bool isDefaultVersion = string.Equals(version,
                FormattableString.Invariant($"{versioning.DefaultMajorVersion}.{versioning.DefaultMinorVersion}"),
                StringComparison.Ordinal);
            operation.Parameters.Add(new OpenApiParameter
            {
                Name = versioning.HeaderName,
                In = ParameterLocation.Header,
                Required = headerRoute && (!versioning.AssumeDefaultVersionWhenUnspecified || !isDefaultVersion),
                Description = headerRoute
                    ? "Selects the API version described by this document. Omission uses the configured default only when enabled."
                    : "Optional version header; if supplied, it must agree with the URL version.",
                Schema = new OpenApiSchema { Type = JsonSchemaType.String, Enum = [JsonValue.Create(version)] }
            });
        }

        operation.Responses ??= [];
        if (operation.Responses.TryGetValue("200", out IOpenApiResponse? response) && response is OpenApiResponse success)
        {
            success.Headers ??= new Dictionary<string, IOpenApiHeader>(StringComparer.Ordinal);
            if (versioning.ReportApiVersions)
            {
                success.Headers["api-supported-versions"] = StringHeader("Supported API versions.");
                success.Headers["api-deprecated-versions"] = StringHeader("Deprecated API versions.");
            }

            if (operation.Deprecated)
            {
                success.Headers["Deprecation"] = StringHeader("The requested version is deprecated; the value is true.");
                success.Headers["Link"] = StringHeader("Successor-version link.");
                if (versioning.DeprecatedVersionSunset.HasValue)
                {
                    success.Headers["Sunset"] = StringHeader("Configured removal date in RFC 1123 format.");
                }
            }
        }

        if (versioning.EnableHeaderVersioning)
        {
            operation.Responses.TryAdd("400", new OpenApiResponse
            {
                Description = "Invalid, ambiguous or unsupported API version selection (where applicable)."
            });
        }

        operation.Responses.TryAdd("404", new OpenApiResponse
        {
            Description = "No endpoint matches the requested URL segment version (where applicable)."
        });
    }

    private static void DescribeRateLimitResponse(OpenApiOperation operation)
    {
        operation.Responses ??= [];
        operation.Responses.TryAdd("429", new OpenApiResponse
        {
            Description = "The configured global rate limit was exceeded. Problem Details is returned when accepted; otherwise a plain-text response is possible.",
            Headers = new Dictionary<string, IOpenApiHeader>(StringComparer.Ordinal)
            {
                ["Retry-After"] = StringHeader("Retry delay in seconds, when supplied by the limiter.")
            },
            Content = new Dictionary<string, IOpenApiMediaType>(StringComparer.Ordinal)
            {
                ["application/problem+json"] = new OpenApiMediaType
                {
                    Schema = new OpenApiSchema
                    {
                        Type = JsonSchemaType.Object,
                        Properties = new Dictionary<string, IOpenApiSchema>(StringComparer.Ordinal)
                        {
                            ["type"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["title"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["status"] = new OpenApiSchema { Type = JsonSchemaType.Integer },
                            ["detail"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["instance"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["traceId"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["spanId"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["requestId"] = new OpenApiSchema { Type = JsonSchemaType.String },
                            ["correlationId"] = new OpenApiSchema { Type = JsonSchemaType.String }
                        }
                    }
                },
                ["text/plain"] = new OpenApiMediaType
                {
                    Schema = new OpenApiSchema { Type = JsonSchemaType.String }
                }
            }
        });
    }

    private static OpenApiHeader StringHeader(string description)
    {
        return new()
        {
            Description = description,
            Schema = new OpenApiSchema { Type = JsonSchemaType.String }
        };
    }

    private static void DescribeCookieAuthentication(OpenApiOperation operation, OpenApiDocument document, string cookieName)
    {
        const string scheme = "applicationCookie";
        document.Components ??= new OpenApiComponents();
        document.Components.SecuritySchemes ??= new Dictionary<string, IOpenApiSecurityScheme>(StringComparer.Ordinal);
        document.Components.SecuritySchemes[scheme] = new OpenApiSecurityScheme
        {
            Type = SecuritySchemeType.ApiKey,
            In = ParameterLocation.Cookie,
            Name = cookieName,
            Description = "Application session cookie. Authentication and authorization are enforced by the application."
        };
        operation.Security ??= [];
        operation.Security.Add(new OpenApiSecurityRequirement
        {
            [new OpenApiSecuritySchemeReference(scheme, document)] = []
        });
        operation.Responses ??= [];
        operation.Responses.TryAdd("401", new OpenApiResponse { Description = "Authentication required." });
    }
}
