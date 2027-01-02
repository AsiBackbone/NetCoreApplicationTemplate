using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.OpenIdConnect;

namespace ProjectTemplate.Web.Authentication.Providers.OpenIdConnect;

/// <summary>
/// Runs the NCAT freshness checks around the application's own OpenID Connect events, so that customizing an event
/// cannot remove a check. Every other event is passed through unchanged.
/// </summary>
/// <param name="inner">The events configured by the application.</param>
internal sealed class OpenIdConnectFreshnessEvents(OpenIdConnectEvents inner) : OpenIdConnectEvents
{
    /// <inheritdoc />
    public override async Task RedirectToIdentityProvider(RedirectContext context)
    {
        string? configuredAge = context.ProtocolMessage.MaxAge;
        await inner.RedirectToIdentityProvider(context);

        // Capture last, so that a max_age added or shortened by the application is the value that is enforced. When the application
        // handles the redirect itself, the protected state has already been written and can no longer be changed.
        if (!context.Handled)
        {
            await OpenIdConnectAuthenticationFreshness.CaptureAsync(context, configuredAge);
        }
    }

    /// <inheritdoc />
    public override async Task PushAuthorization(PushedAuthorizationContext context)
    {
        await inner.PushAuthorization(context);
        await OpenIdConnectAuthenticationFreshness.CheckPushAsync(context);
    }

    /// <inheritdoc />
    public override async Task TokenValidated(TokenValidatedContext context)
    {
        // Check first, so that application code never runs for a sign-in that is about to be rejected.
        await OpenIdConnectAuthenticationFreshness.ValidateAsync(context);
        if (context.Result is null)
        {
            await inner.TokenValidated(context);
        }
    }

    /// <inheritdoc />
    public override Task AccessDenied(AccessDeniedContext context)
    {
        return inner.AccessDenied(context);
    }

    /// <inheritdoc />
    public override Task AuthenticationFailed(AuthenticationFailedContext context)
    {
        return inner.AuthenticationFailed(context);
    }

    /// <inheritdoc />
    public override Task AuthorizationCodeReceived(AuthorizationCodeReceivedContext context)
    {
        return inner.AuthorizationCodeReceived(context);
    }

    /// <inheritdoc />
    public override Task MessageReceived(MessageReceivedContext context)
    {
        return inner.MessageReceived(context);
    }

    /// <inheritdoc />
    public override Task RedirectToIdentityProviderForSignOut(RedirectContext context)
    {
        return inner.RedirectToIdentityProviderForSignOut(context);
    }

    /// <inheritdoc />
    public override Task RemoteFailure(RemoteFailureContext context)
    {
        return inner.RemoteFailure(context);
    }

    /// <inheritdoc />
    public override Task RemoteSignOut(RemoteSignOutContext context)
    {
        return inner.RemoteSignOut(context);
    }

    /// <inheritdoc />
    public override Task SignedOutCallbackRedirect(RemoteSignOutContext context)
    {
        return inner.SignedOutCallbackRedirect(context);
    }

    /// <inheritdoc />
    public override Task TicketReceived(TicketReceivedContext context)
    {
        return inner.TicketReceived(context);
    }

    /// <inheritdoc />
    public override Task TokenResponseReceived(TokenResponseReceivedContext context)
    {
        return inner.TokenResponseReceived(context);
    }

    /// <inheritdoc />
    public override Task UserInformationReceived(UserInformationReceivedContext context)
    {
        return inner.UserInformationReceived(context);
    }
}
