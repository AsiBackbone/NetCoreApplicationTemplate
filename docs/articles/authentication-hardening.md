# Production Authentication Hardening Checklist

## .NET 11 CSRF and external authentication review (#740)

Retain the global MVC `AutoValidateAntiforgeryTokenAttribute` and explicit
login/logout token requirements. Do not set `DisableCsrfProtection` or disable
tokens globally. The automatic framework check evaluates browser origin metadata;
its verdict is enforced by participating consumers, not universally by every
endpoint. The token and metadata defenses share framework infrastructure, so
independent double rejection must not be assumed.

| Endpoint | Required baseline |
| --- | --- |
| Safe GET/HEAD/OPTIONS | No state changes; no token requirement solely for the method. |
| MVC/Razor form writes | Keep token validation, including browsers without Fetch Metadata. |
| Cookie-authenticated JSON writes | Require the paired cookie and request token header; do not rely on content type or CORS alone. |
| Authentication-disabled scaffold | Keep the MVC token filter; disabling authentication does not remove all browser-driven mutation risks. |
| Future bearer-only API | A narrow exemption may be reviewed only after proving cookies and other ambient credentials cannot authorize the operation. No bearer handler is shipped by this baseline. |
| Additional-data/compliance requirements | Preserve token issuance and validation, including any custom `IAntiforgeryAdditionalDataProvider`. |
| External authentication callback | Use provider-specific protocol validation; do not add broad MVC or middleware exemptions. |

A credentialed CORS allowlist can affect the automatic origin verdict but is not
an NCAT token exemption. Review same-site sibling origins as separate trust
boundaries. Test missing and malformed metadata, invalid/missing tokens, valid
same-origin tokens, and whether rejected handlers actually mutate state.

For OIDC, NCAT exposes `MaxAgeSeconds`, maps it to the native `MaxAge` option,
and validates signed `auth_time` against the protected transaction state and
configured clock skew. Validate missing, malformed, stale and future values
with the selected provider; do not enable the process-wide
`Microsoft.AspNetCore.Authentication.OpenIdConnect.DisableMaxAgeValidation`
compatibility switch. Retain `SaveTokens=false` by default. NCAT's compensating
freshness control remains required until the native .NET 11 implementation is
independently verified against these regressions.

Review external challenge allowlists, OAuth state/correlation, OIDC nonce and
form-post, and SAML response validation with the actual configured handlers.
A callback is not exempt from protocol security because it originates cross-site.
Do not infer successful callback validation from registration-only tests.
For SAML, `ModulePath` is a handler prefix; the ACS is `ModulePath` plus `/Acs`.
The default `/Saml2` prefix therefore produces `/Saml2/Acs`.

Persisted external identities use exact ordinal equality for the provider name
and provider user ID pair. Casing, whitespace, and Unicode normalization forms
are identity-significant and are preserved. A provider-neutral binary identity
key enforces the same contract on SQLite and SQL Server without inheriting the
database's text collation. The migration derives that key from each record's
existing persisted pair, which remains authoritative; it does not guess at
pre-persistence input that earlier versions normalized.

Authentication scheme lookup remains a separate operation governed by the
registered handler names and the selectable-scheme allowlist. Never reuse or
infer that lookup behavior when comparing persisted external identities.
`NormalizedProviderName` remains available only for administrative lookup and
is not an authentication or uniqueness key.

References: [ASP.NET Core antiforgery](https://learn.microsoft.com/en-us/aspnet/core/security/anti-request-forgery?view=aspnetcore-11.0),
[OIDC authentication freshness](https://learn.microsoft.com/en-us/aspnet/core/breaking-changes/11/openid-connect-max-age-validates-auth-time).

The template enables a local cookie session handler in the default scaffold and provides starter configuration for optional external providers. It does not include local user accounts, a credential form, a seeded user, or an enabled sign-in provider. Production authentication remains provider-specific and environment-specific.

Authentication establishes identity. Authorization determines whether that identity may access an endpoint or operation. The default scaffold also requires authentication for unannotated routed endpoints through the fallback authorization policy, but neither that policy nor starter provider configuration completes a production security model.

Treat this checklist as required review before deploying any generated application that enables cookie authentication, OpenID Connect, SAML2, Microsoft, Google, GitHub, or another provider.

## Baseline Principle

The template provides concrete baseline behavior: cookie configuration, provider registration seams, startup validation, claims transformation, authenticated fallback access, and explicit anonymous endpoint exceptions. The consuming application still owns real redirect URIs, provider trust boundaries, claim semantics, MFA policy, session policy, and protected configuration.

Before deployment, confirm:

- Every enabled provider has production-owned settings.
- Placeholder development values have been replaced.
- Environment-specific URLs match externally visible host names.
- Claims are translated into application-owned meanings before they drive authorization.
- Login, logout, session timeout, access-denied, and MFA expectations are tested.
- The anonymous endpoint allowlist and fallback authorization posture match the application design.

## HTTPS, Reverse Proxy, and Forwarded Headers

- Confirm production traffic uses HTTPS through the intended trust boundary.
- Configure forwarded headers only for trusted proxy networks or known proxies.
- Confirm the application sees the correct external scheme, host, and path base.
- Confirm login, callback, logout, and access-denied flows use the public origin.
- Test security headers, HTTPS redirection, and callbacks behind the deployed proxy.

## Authentication Cookie Secure Policy

The authentication session cookie uses `CookieSecurePolicy.Always` by default. The cookie therefore receives the `Secure` attribute independently of the request scheme perceived by the application. Production deployments must serve authentication flows over HTTPS; a reverse-proxy or forwarded-header misconfiguration does not downgrade this cookie to a non-secure cookie.

Local plain-HTTP session cookies are available only through an explicit Development-only override:

```json
{
  "ProjectTemplate": {
    "Authentication": {
      "Cookie": {
        "AllowInsecureHttp": true
      }
    }
  }
}
```

Place this override only in local `appsettings.Development.json`, user secrets, or another Development-only configuration source. When enabled in Development, the cookie uses `CookieSecurePolicy.SameAsRequest`, so an HTTP request can receive the cookie without the `Secure` attribute.

Startup validation rejects `ProjectTemplate:Authentication:Cookie:AllowInsecureHttp=true` in Testing, Staging, Production, or any environment other than Development. Do not use the override to compensate for TLS, proxy, forwarded-header, certificate, or callback configuration problems.

## Redirect, Callback, ACS, and Logout URLs

- Register OIDC and OAuth redirect URIs exactly.
- Match SAML assertion consumer service URLs to deployed metadata.
- Separate local development callbacks from production callbacks.
- Avoid wildcard redirect registrations unless explicitly required and reviewed.
- Keep return URLs local or otherwise strictly validated.
- Review provider metadata, entity IDs, callback paths, and module paths per environment.

## Cookie Security

- Require secure transport for authentication cookies in production.
- Keep cookies `HttpOnly` unless a different design explicitly requires otherwise.
- Confirm `SameSite` behavior works with the selected provider flows.
- Avoid cookie-name, domain, and path collisions across applications.
- Document sliding expiration, absolute expiration, and session timeout.
- Verify logout clears the intended local cookie.

## Data Protection Key Persistence

Authentication cookies and antiforgery tokens depend on ASP.NET Core Data Protection. Persist the configured key ring on durable, access-restricted storage, and ensure every replica uses the same key ring and `ProjectTemplate:DataProtection:ApplicationName`. A container-local or pod-local key ring causes active sessions to fail after replacement and allows replicas to reject one another's cookies.

Treat key-ring files as security-sensitive material. Protect them at rest using organization-approved storage or key management controls, retain them for the lifetime of protected payloads, and test sign-in plus antiforgery flows across replica boundaries and rolling restarts. See [Deployment Notes](deployment.md#data-protection-key-ring) for configuration and volume guidance.

## Claims Translation and Authorization

Do not wire raw external claims directly into application authorization without a translation strategy.

- Identify a stable subject identifier.
- Normalize provider-specific claims into application-owned claim names.
- Map external groups to application roles deliberately.
- Define conflict behavior when multiple providers can authenticate the same user.
- Add tests for every transformation that affects named authorization policies.
- Test missing-role and missing-permission cases as denied access.

The fallback authorization policy establishes an authenticated-user floor. Named role, permission, claim, and custom policies must still be applied where stronger authorization is required.

## .NET 11 external authentication transaction boundaries

- External challenge selection remains restricted to the exact selectable scheme name and a local return URL. A scheme lookup is not an external account identity comparison.
- `ProjectTemplate:Authentication:Providers:OpenIdConnect:MaxAgeSeconds` is optional. Omit it to leave `max_age` unspecified; zero requests fresh authentication. Negative values are rejected when the provider is enabled.
- NCAT temporarily enforces authentication freshness because the validated ASP.NET Core 11.0.0 baseline did not reject invalid authentication times in integration tests. NCAT records the requested age in protected transaction state and checks the validated ID token for exactly one nonnegative integral JSON `auth_time` within the supported Unix timestamp range. Missing, invalid, stale or excessively future-dated values fail authentication. The check respects token-validation clock skew and does not change local session lifetime.
- Freshness is supported for the authorization-code flow and the ID-token-only flow. Hybrid flows with `max_age` fail closed until both ID tokens can be verified. Customize provider events with `services.Configure<OpenIdConnectOptions>(scheme, options => options.Events...)`. NCAT applies its checks after those calls and runs your handlers as well: after its own check for token validation, and before it for redirects and pushed authorization. Your token-validation handler does not run for a sign-in that fails the check. When `MaxAgeSeconds` is set, replacing the checks with `EventsType` or a later `PostConfigure` is rejected when the options are first used. A redirect handler can add or shorten `max_age`; removing or increasing it stops the sign-in with an error. Do not change `max_age` after protected state is created. Revalidate native enforcement before removing this temporary control.
- Keep state, nonce, correlation, signature, audience and issuer validation enabled. Do not add a global antiforgery exemption for identity provider callbacks. The registered remote authentication handler owns its protocol callback; normal MVC unsafe actions retain their token requirements.
- Retain `SaveTokens=false` unless the consumer has an explicit token-storage strategy. Do not use a process-wide freshness compatibility switch to conceal incompatible provider behavior.
- Test each deployed provider with its actual callback URL, response mode, cookies, proxy configuration and trust material. Offline handler tests do not replace live OAuth code redemption or signed SAML assertion validation.

See [Microsoft's max_age migration guidance](https://learn.microsoft.com/en-us/aspnet/core/breaking-changes/11/openid-connect-max-age-validates-auth-time).

## Provider Credentials and Tokens

- Keep provider credentials and signing material outside committed configuration.
- Confirm values can be rotated without rebuilding the application.
- Retain `ProjectTemplate:Authentication:Providers:OpenIdConnect:SaveTokens=false` outside Development. In 3.0, enabling the provider with `SaveTokens=true` fails non-Development startup because it stores access, identity, and refresh tokens inside the client authentication session, increases cookie size, and sends that material with requests. Development permits the setting for explicit local protocol testing. Production applications that call downstream APIs should add a reviewed server-side token store instead of persisting provider tokens in the authentication cookie.
- Align token, cookie, refresh, and session lifetimes.
- Confirm logs exclude authorization codes, assertions, cookies, and provider credentials.
- Keep certificate and issuer validation enabled in production.

## Login, Logout, Session, and MFA Behavior

- Confirm login starts the expected provider challenge.
- Confirm callback handling succeeds through the deployed public URL.
- Confirm explicit anonymous login and failure endpoints do not create redirect loops.
- Confirm `POST /Account/Logout` requires an authenticated user and anti-forgery validation.
- Confirm session expiration requires reauthentication.
- Define behavior for disabled users and changed roles or groups.
- Confirm provider-owned MFA or step-up behavior for high-risk operations.

## Minimum Smoke-Test Matrix

| Scenario | Expected result |
|---|---|
| Anonymous request to protected browser route | Redirects through the configured challenge scheme. |
| Anonymous request to protected API route | Returns the configured API authentication challenge response. |
| Explicit anonymous route | Remains reachable without authentication. |
| Successful login | Returns with the expected local session. |
| Invalid callback or unknown provider | Fails safely. |
| External or malformed return URL | Is rejected or handled safely. |
| Claims transformation | Produces the required application-owned claims. |
| Missing required authorization claim | Is denied. |
| Logout | Requires authentication and anti-forgery validation and clears local session state. |
| Reverse-proxy deployment | Uses the public HTTPS origin for redirects and callbacks. |

## Release Review Sign-Off

Record the following decisions in the consuming application's deployment notes:

- Enabled providers and production registration identifiers.
- Approved redirect, callback, ACS, and logout URLs.
- Cookie lifetime and session policy.
- Claims translation and authorization policy contract.
- Explicit anonymous endpoint allowlist.
- Fallback authorization setting and any application-wide opt-out.
- Provider metadata validation and MFA ownership.
- Smoke-test results.

A generated application can be production-oriented without being production-complete. Production readiness requires binding the baseline to the consuming application's real identity provider, deployment, claims, session, authorization, and operational policies.
