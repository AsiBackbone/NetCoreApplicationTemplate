# NetCoreApplicationTemplate 3.0.0 Release Notes

> **Candidate status:** 3.0.0 has not been published. The installation command
> below becomes valid only after protected publication and post-publication
> verification succeed. Remove this notice before creating the stable tag.

3.0.0 is the .NET 11 major release of NetCoreApplicationTemplate. The current
 candidate baseline uses SDK 11.0.101, .NET/ASP.NET Core runtime 11.0.1,
 `net11.0`, C# 15 and aligned ASP.NET Core/EF Core 11.0.1 dependencies. .NET 11
 is a Standard Term Support release;
consumers must remain current on supported servicing patches.

The 2.x/.NET 10 line remains independently serviceable under the repository
support policy. Installing 3.0.0 changes future scaffolds only. It does not
rewrite an application generated from 2.x.

## Major compatibility changes

- Shared framework, language, version, restore, analyzer and build-quality
  parameters remain in root `Directory.Build.props`. Package versions remain
  in root `Directory.Packages.props`; project files do not duplicate them.
- Non-Development startup rejects missing, empty or wildcard `AllowedHosts` by
  default. A documented opt-out retains a warning for deployments whose trusted
  external boundary performs host validation.
- Enabled OpenID Connect providers reject `SaveTokens=true` outside Development.
  Use a reviewed server-side token store if downstream API tokens are required.
- SQL Server scaffolds target SQL Server 2019 compatibility level 150 and omit
  SQLite-specific migrations. Generate and review provider-specific migrations.
- Linux x64 deployments require the .NET 11 x86-64-v2 CPU baseline. ARM64 has
  its own platform requirements and must not be assessed with x86 feature flags.

See the [2.x to 3.0 migration guide](v2-to-v3-migration.md) for configuration,
database, deployment and rollback instructions.

## Security and authentication

Global antiforgery validation remains in place for unsafe MVC requests. The
release validates same-origin and cross-origin token boundaries without adding
broad callback exemptions. OAuth, OIDC and SAML challenge/callback behavior is
covered, including OIDC freshness (`max_age`/`auth_time`) and the signed,
state-bound SAML form-post flow. The Sustainsys module path is `/Saml2`, which
produces the `/Saml2/Acs` callback.

External-login persistence now derives a length-prefixed binary identity key
from the exact ordinal provider and provider-user-ID pair. This prevents a
database collation from merging identities that differ by case or ambiguous
string boundaries. Existing rows are backfilled from their authoritative
stored pair.

Generated Production deployments must deliberately configure host and proxy
trust. Data Protection persistence and key encryption remain deployment-owned;
the application warns about unsafe path/certificate conditions but cannot
prove that arbitrary storage is durable or shared.

## Native OpenAPI

3.0 adds native ASP.NET Core OpenAPI document generation while preserving the
existing API version negotiation and Sunset behavior. OpenAPI is enabled in
Development and disabled by default in other environments. No interactive
Swagger UI dependency is added.

OpenAPI is an interoperability description, not an authorization mechanism.
Authentication and authorization still control every operation. Consumers
that expose the document outside Development should validate PathBase/server
values, response contracts and client or gateway compatibility.

## Accessibility and localization

Template-owned browser pages now expose culture-aware `lang` and `dir`
metadata, skip navigation, visible keyboard focus, and forced-colors behavior.
Repository integration tests protect those document-shell contracts, while the
project accessibility policy requires manual keyboard, screen-reader, contrast,
zoom/reflow, and forced-colors evidence for presentation-affecting releases.

The generated application registers ASP.NET Core localization and validates
`ProjectTemplate:Localization`. Standard query-string, cookie, and
`Accept-Language` providers select only configured cultures; the applied
culture is reported through `Content-Language`. Template-owned UI strings live
in a neutral resource file so consumers can add culture-specific resources
without rewriting the generated views.

## Data integrity and background recovery

EF Core 11 validation covers SQLite and SQL Server 2019 compatibility,
provider-specific migration boundaries, split-query concurrency and the
unchanged audit-completion v1 canonicalization vectors. The template does not
automatically apply production migrations.

Audit outbox and reconciliation workers now make transient retry and terminal
host-failure behavior explicit. Recovery tests cover transaction rollback,
ambiguous outcomes, idempotent replay, concurrent remediation, cancellation,
stop timeouts and multiple failing DI disposables. Deployments must monitor the
backlog and health signals and restart a process after terminal worker failure.

## HTTP, telemetry and containers

HTTP OpenTelemetry instrumentation removes raw path, query and URI tags that
can contain identifiers or secrets and avoids duplicate instrumentation. Tests
inspect serialized OTLP data and exercise representative real-Kestrel protocol,
forwarded-header, error-handling, compression and rate-limiting behavior.

The generated containers use digest-pinned .NET 11 SDK and ASP.NET Core images.
Native Linux x64 smoke jobs validate build, non-root execution, explicit
writable mounts, liveness and OWASP ZAP. Native ARM64 passed the same checks on
an earlier 3.0.0 candidate but is not part of the release gate. Development Compose is not a
production read-only-root certification; review the deployment preflight for
host/proxy trust, filesystem mounts, target CPU/OS and readiness behavior.

## Distribution assurance

The candidate package is installed by exact ID/version from an isolated feed
and all six authentication/database combinations are restored, built and
tested with Microsoft.Testing.Platform. Signature-policy tests cover a valid
repository-signed package, unsigned accept/require behavior, an untrusted
signer and tampering.

NuGet.org repository signing, NuGet author signing, detached Sigstore bundles,
GitHub provenance, SBOMs and hashes remain distinct controls. Native NuGet
author signing is not required: [ADR-0006](../adr/0006-adopt-organization-release-signing-policy.md)
adopts the organization release-signing policy and supersedes the ADR-0005
deferral, including the review renewed for 3.0.0. A consumer policy that
requires an NCAT author certificate is not satisfied by any current control.
The protected release workflow verifies
the exact GitHub Release package and separately downloads and tests the bytes
served by NuGet.org after publication.

## Updating and rollback

Read and apply the migration guide in the consuming repository, refresh its
central package versions and lock files, generate provider-compatible database
migrations, and run the full application test and deployment preflight. Keep a
tested .NET 10 artifact and compatible database rollback plan until migration
is accepted.

Install the template with:

```text
dotnet new install NetCoreApplicationTemplate::3.0.0
```

Updating the installed template does not update generated source. If a public
release fails post-publication validation, preserve the immutable evidence and
publish a corrected version; do not replace or repush 3.0.0.

See the [changelog](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/CHANGELOG.md)
for the complete change list.
