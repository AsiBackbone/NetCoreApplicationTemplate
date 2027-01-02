using Microsoft.AspNetCore.Authentication.OpenIdConnect;
using Microsoft.Extensions.Options;

namespace ProjectTemplate.Web.Authentication.Providers.OpenIdConnect;

/// <summary>
/// Adds the NCAT freshness checks to one OpenID Connect scheme after the application has configured its options, and
/// rejects options that request freshness but would bypass the checks.
/// </summary>
/// <param name="scheme">The authentication scheme to protect.</param>
internal sealed class OpenIdConnectFreshnessOptionsSetup(string scheme)
    : IPostConfigureOptions<OpenIdConnectOptions>, IValidateOptions<OpenIdConnectOptions>
{
    /// <inheritdoc />
    public void PostConfigure(string? name, OpenIdConnectOptions options)
    {
        if (name == scheme && options.Events is not OpenIdConnectFreshnessEvents)
        {
            options.Events = new OpenIdConnectFreshnessEvents(options.Events ?? new OpenIdConnectEvents());
        }
    }

    /// <inheritdoc />
    public ValidateOptionsResult Validate(string? name, OpenIdConnectOptions options)
    {
        // The handler resolves EventsType from dependency injection and then ignores Events. Validation runs after all
        // post-configuration, so it also catches a later replacement of Events.
        return name == scheme && options.MaxAge.HasValue &&
            (options.EventsType is not null || options.Events is not OpenIdConnectFreshnessEvents)
            ? ValidateOptionsResult.Fail(
                $"OIDC scheme '{scheme}' sets MaxAge, but its authentication freshness checks were replaced. " +
                "Customize OpenIdConnectOptions.Events with Configure, not PostConfigure or EventsType.")
            : ValidateOptionsResult.Success;
    }
}
