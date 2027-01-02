using System.Globalization;
using System.IdentityModel.Tokens.Jwt;
using System.Text.Json;
using Microsoft.AspNetCore.Authentication.OpenIdConnect;
using Microsoft.IdentityModel.JsonWebTokens;
using Microsoft.IdentityModel.Tokens;

namespace ProjectTemplate.Web.Authentication.Providers.OpenIdConnect;

/// <summary>
/// Temporary NCAT enforcement of requested OIDC authentication freshness.
/// Remove only after native enforcement is verified against the regression suite.
/// </summary>
internal static class OpenIdConnectAuthenticationFreshness
{
    private const string _stateKey = "ncat.oidc.max_age";
    private const string _noMaxAge = "none";
    private const long _maximumUnixSeconds = 253402300799;

    internal static Task CaptureAsync(RedirectContext context, string? configuredAge)
    {
        string? requestedAge = context.ProtocolMessage.MaxAge;
        if (configuredAge is not null && IsWeakened(configuredAge, requestedAge))
        {
            throw new InvalidOperationException("An OIDC event handler must not remove or increase the configured max_age.");
        }

        if (requestedAge is null)
        {
            context.Properties.Items[_stateKey] = _noMaxAge;
            return Task.CompletedTask;
        }

        if (!TryReadAge(requestedAge, out _))
        {
            throw new InvalidOperationException("OIDC max_age must be a nonnegative integer within the supported range.");
        }

        // The handler does not raise TokenValidated for both ID tokens in hybrid flow.
        // Do not advertise freshness for a flow we cannot fully enforce.
        if (context.ProtocolMessage.ResponseType is not ("code" or "id_token"))
        {
            throw new InvalidOperationException("NCAT OIDC freshness currently supports code and id_token response types only.");
        }

        context.Properties.Items[_stateKey] = requestedAge;
        return Task.CompletedTask;
    }

    internal static Task CheckPushAsync(PushedAuthorizationContext context)
    {
        return !context.Properties.Items.TryGetValue(_stateKey, out string? capturedAge) ||
            !string.Equals(capturedAge == _noMaxAge ? null : capturedAge, context.ProtocolMessage.MaxAge, StringComparison.Ordinal)
            ? throw new InvalidOperationException("OIDC max_age must not change after the authorization state is protected.")
            : Task.CompletedTask;
    }

    internal static Task ValidateAsync(TokenValidatedContext context)
    {
        if (context.Properties is null ||
            !context.Properties.Items.TryGetValue(_stateKey, out string? requestedAge))
        {
            // Reject older in-flight transactions if freshness is now required.
            if (context.Options.MaxAge.HasValue)
            {
                context.Fail("OIDC authentication freshness state is missing. Restart authentication.");
            }

            return Task.CompletedTask;
        }

        if (requestedAge == _noMaxAge)
        {
            return Task.CompletedTask;
        }

        if (!TryReadAge(requestedAge, out long maxAge) ||
            !TryReadAuthenticationTime(context.SecurityToken, out long authenticationTime))
        {
            context.Fail("OIDC authentication freshness requires a valid signed auth_time claim.");
            return Task.CompletedTask;
        }

        DateTimeOffset now = context.Options.TimeProvider?.GetUtcNow() ?? DateTimeOffset.UtcNow;
        double elapsedSeconds = (now - DateTimeOffset.FromUnixTimeSeconds(authenticationTime)).TotalSeconds;
        double skewSeconds = context.Options.TokenValidationParameters.ClockSkew.TotalSeconds;
        if (elapsedSeconds < -skewSeconds || elapsedSeconds > maxAge + skewSeconds)
        {
            context.Fail("OIDC authentication time is outside the requested freshness window.");
        }

        return Task.CompletedTask;
    }

    private static bool IsWeakened(string configuredAge, string? requestedAge)
    {
        return requestedAge is null ||
            (TryReadAge(configuredAge, out long configured) && TryReadAge(requestedAge, out long requested) &&
                requested > configured);
    }

    private static bool TryReadAge(string? value, out long seconds)
    {
        return long.TryParse(value, NumberStyles.None, CultureInfo.InvariantCulture, out seconds) &&
            seconds >= 0 && seconds <= _maximumUnixSeconds;
    }

    private static bool TryReadAuthenticationTime(SecurityToken token, out long seconds)
    {
        seconds = 0;
        // Read the validated token itself, not mapped claims or UserInfo.
        string? payload = token switch
        {
            JsonWebToken jsonToken => (jsonToken.InnerToken ?? jsonToken).EncodedPayload,
            JwtSecurityToken jwtToken => (jwtToken.InnerToken ?? jwtToken).RawPayload,
            _ => null
        };
        if (string.IsNullOrEmpty(payload))
        {
            return false;
        }

        try
        {
            using var document = JsonDocument.Parse(Base64UrlEncoder.DecodeBytes(payload));
            if (document.RootElement.ValueKind != JsonValueKind.Object)
            {
                return false;
            }

            bool found = false;
            foreach (JsonProperty property in document.RootElement.EnumerateObject())
            {
                if (!property.NameEquals("auth_time"))
                {
                    continue;
                }

                if (found || property.Value.ValueKind != JsonValueKind.Number ||
                    !property.Value.TryGetInt64(out seconds) || seconds < 0 || seconds > _maximumUnixSeconds)
                {
                    return false;
                }

                found = true;
            }

            return found;
        }
        catch (JsonException)
        {
            return false;
        }
        catch (FormatException)
        {
            return false;
        }
    }
}
