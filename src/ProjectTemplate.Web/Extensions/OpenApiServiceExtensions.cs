using Microsoft.AspNetCore.Mvc.ApiExplorer;
using Microsoft.AspNetCore.Mvc.Controllers;
using Microsoft.OpenApi;
using ProjectTemplate.Web.Authentication.Options;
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
                return Task.CompletedTask;
            });
        });
    }
}
