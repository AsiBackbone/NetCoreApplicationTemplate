using Microsoft.Extensions.Options;
using ProjectTemplate.Web.Authentication.Extensions;
using ProjectTemplate.Web.Options;

namespace ProjectTemplate.Web.Extensions;

/// <summary>
/// Maps documentation only when enabled, without bypassing the application authorization posture.
/// </summary>
public static class OpenApiEndpointExtensions
{
    public static WebApplication MapApplicationOpenApi(this WebApplication app)
    {
        ArgumentNullException.ThrowIfNull(app);
        if (!app.Services.GetRequiredService<IOptions<ApplicationOpenApiOptions>>().Value.Enabled)
        {
            return app;
        }

        // Native named documents are registered individually and filtered by API Explorer group.
        // The analyzer expects the optional versioning OpenAPI adapter, which is not used here.
#pragma warning disable AV0030 // Explicit native document-per-version registration; covered by contract tests.
        IEndpointConventionBuilder endpoint = app.MapOpenApi();
#pragma warning restore AV0030
        if (!app.Environment.IsDevelopment())
        {
            endpoint.RequireAuthorization(ApplicationAuthorizationPolicyNames.AdministratorRole);
        }

        return app;
    }
}
