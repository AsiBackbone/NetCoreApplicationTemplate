# Migrate a 2.x Generated Application to 3.0

Version 3.0 moves the generated baseline to .NET 11 and makes deployment security posture more explicit. Installing the 3.0 template does not update an existing application; apply and review these changes in the consuming repository.

## Central build and dependency baseline

Move shared SDK build parameters to the repository-root `Directory.Build.props` and package versions to `Directory.Packages.props`. The 3.0 generated baseline targets `net11.0`, uses C# 15, enables nullable reference types, implicit usings, analyzers, warnings-as-errors, deterministic builds, locked restore, and Central Package Management. Do not copy versions or these shared build parameters into individual project files.

Pin SDK 11.0.101 or a later 11.0.1xx patch in `global.json`, refresh every `packages.lock.json` with the approved central versions, and validate with locked restore before building.

## Configuration precedence

.NET 11 treats an empty string from configuration added through `AddConfiguration` as present. It overrides an earlier provider value; it no longer causes the earlier value to win. Audit custom chained configuration, deployment adapters, environment variables, secret-store projections, and command-line composition for every security-sensitive setting.

At minimum, test missing, empty, whitespace, malformed, and valid overrides for:

- `AllowedHosts`.
- `ProjectTemplate:DataProtection` application name, key-ring path, certificate path, and certificate password.
- `ProjectTemplate:ForwardedHeaders` enablement, processed headers, trust boundaries, forward limit, and forwarded-host allowlist.
- `ProjectTemplate:RateLimiting` enablement, permit/window/queue values, IPv6 partition prefix, and unknown-client behavior.
- `ProjectTemplate:Authentication`, external provider configuration, and `SaveTokens`.
- `ProjectTemplate:Authorization`, security headers, request logging, telemetry, API versioning, health checks, and data access.

The .NET 11 environment configuration provider preserves an empty process value as an override when the host supplies it. External shells, hosting platforms, secret-store projections, and configuration adapters can still omit or transform empty variables before .NET receives them. Reproduce the deployed provider order and transport instead of assuming every source behaves identically.

## New non-Development startup rules

Configure exact public host names in `AllowedHosts`. Missing, empty, and wildcard values now fail startup outside Development. `ProjectTemplate:SecurityPosture:RequireExplicitAllowedHosts=false` is an explicit opt-out for deployments where a trusted external boundary performs host validation; it retains warning event `1005`.

Keep `ProjectTemplate:ForwardedHeaders:RequireExplicitProxyTrust=true` and provide `KnownProxies` or `KnownNetworks` when forwarded client addresses and rate limiting are enabled. The existing `false` opt-out retains a warning instead of enforcing the trust boundary.

Keep OpenID Connect `SaveTokens=false`. An enabled provider with `SaveTokens=true` now fails outside Development. Use a reviewed server-side token store when the application must call downstream APIs.

Data Protection relative-path and missing-certificate conditions remain warnings `1003` and `1004`. Configure an absolute path on durable, access-restricted storage shared by every replica and encrypt the key ring with a certificate or approved storage control. An absolute path only removes the relative-path warning; the application cannot prove that arbitrary deployment storage is persistent or shared.

## Generated option combinations

Review the intended `authProvider` and `dbProvider` posture rather than assuming the defaults:

- `authProvider=cookie` enables cookie authentication and the authenticated fallback policy. Unannotated routed endpoints require authentication; only deliberately anonymous endpoints remain public.
- `authProvider=none` disables application authentication and the fallback policy. Explicit authorization policies still protect annotated routes, and global antiforgery validation still protects unsafe MVC requests that use ambient credentials.
- `dbProvider=sqlite`, `sqlserver`, and `none` select the generated data configuration independently of authentication.

Pack and install the template package, generate all six authentication/database combinations, and run each generated solution's locked restore, Release build, and tests. Source-tree tests alone do not establish the packaged scaffold contract.

## Request protection and external authentication

Keep antiforgery validation on cookie-authenticated unsafe MVC requests. The
3.0 template retains the global antiforgery filter and tests same-origin,
cross-origin, missing or malformed metadata and token cases. CORS permission is
not an antiforgery exemption. If an endpoint is deliberately bearer-only,
document and test that boundary instead of disabling antiforgery broadly.

Review external provider configuration during migration:

- Keep the external challenge scheme allowlist.
- Keep OpenID Connect `SaveTokens=false` unless a reviewed server-side token
  store replaces authentication-property token persistence.
- Configure OIDC `max_age` only with the expected `auth_time` freshness and
  clock-skew behavior.
- Use `/Saml2` as the Sustainsys handler module path; the assertion consumer
  service endpoint is `/Saml2/Acs`.
- Preserve exact ordinal provider and provider-user-ID equality. The 3.0
  migration adds a length-prefixed identity key so database collation cannot
  merge identities that differ by case or pair boundaries.

## Native OpenAPI exposure

3.0 adds native `Microsoft.AspNetCore.OpenApi` document generation without an
interactive Swagger UI. `ProjectTemplate:OpenApi:Enabled` is true in the
Development settings and false in the base settings. Missing configuration
therefore remains closed outside Development; enabling it in another
environment is an explicit deployment decision.

The document describes application operations but does not grant access.
Authentication and authorization continue to govern execution. Validate the
generated OpenAPI document, selected server/PathBase values, response schemas
and downstream client or gateway tooling before using it as an integration
contract. Existing API version negotiation and Sunset behavior remain in
place.

## Data access and SQL compatibility

The SQL Server baseline retains SQL Server 2019 and database compatibility
level 150. Do not adopt a translation that requires compatibility level 160
without making that deployment requirement explicit. SQL Server scaffolds no
longer carry the SQLite-specific migration history or migration tests; create,
review and apply a provider-specific initial migration.

The host still owns schema lifecycle. The template does not automatically run
production migrations. Test both a zero-migration database and the intended
initial migration flow, encryption and `TrustServerCertificate=False` outside
Development, transaction rollback, concurrency and retry behavior.

The audit-completion v1 canonicalization contract remains compatible. Preserve
the committed contract vectors when updating persistence code; do not
regenerate them to conceal drift. If an intentional incompatible
canonicalization change is required, version the contract and retain
verification of historical receipts.

## Audit workers and host failure policy

The outbox and reconciliation workers distinguish transient failures from
terminal failures. Transient provider failures use bounded retry delay;
unexpected cancellation, permanent failures and exhausted recovery remain
observable host failures. Deployments should restart a failed process and
monitor backlog age, dead-letter state and reconciliation health rather than
assuming every worker exception is swallowed.

Preserve transaction rollback and idempotent replay around ambiguous outcomes.
Do not duplicate an external side effect merely because a database commit or
acknowledgement could not be observed. Exercise graceful cancellation, stop
timeouts and failure aggregation from multiple scopes or disposables in the
consumer's hosting environment.

## HTTP pipeline and telemetry privacy

The 3.0 HTTP instrumentation records bounded route information and removes raw
path, query and URI tags that can carry identifiers or secrets. Retain that
redaction when adding custom OpenTelemetry enrichment, and inspect serialized
OTLP output rather than assuming in-memory filters cover every exporter.

The modern ASP.NET Core rate limiter remains in use; the removed legacy
ConcurrencyLimiter middleware is not part of the template. Real Kestrel can
reject malformed protocol input before application middleware, so do not
promise Problem Details for every protocol-level rejection. Preserve explicit
proxy trust, security headers, compression `Vary` behavior, unknown-client
rate-limit partitions and IP privacy.

The .NET 11 `DateOnly`/`TimeOnly` compatibility change concerns invalid style
and format arguments throwing `ArgumentException`; it does not mean every
malformed date string throws. Review only actual parsing call sites and keep
ordinary invalid-input handling distinct from programmer configuration errors.

## Package trust and release evidence

NuGet.org repository signing, project-controlled author signing, detached
Sigstore bundles, GitHub provenance, SBOMs and hashes are separate controls.
NCAT 3.0 packages carry no author signature: [ADR-0006](../adr/0006-adopt-organization-release-signing-policy.md)
adopts the organization release-signing policy, under which native NuGet
author signing is not required, and supersedes the ADR-0005 deferral. A
consumer policy that requires an NCAT author certificate is not satisfied.
Official artifacts must still be produced by the protected workflow. Do not
disable .NET 11 template signature verification to accept a local or private
feed. Configure the feed and signer trust deliberately and test unsigned,
untrusted and tampered cases.

Before production adoption, validate the exact GitHub Release package and the
separately repository-signed bytes served by NuGet.org. Install the exact ID
and version in a clean SDK/template cache and run all six scaffold variants.
The two package copies need not have identical hashes because NuGet.org signing
changes the package bytes.

## Validation

For the repository and every generated application, run:

```powershell
dotnet restore .\<solution>.slnx --locked-mode
dotnet build .\<solution>.slnx --configuration Release --no-restore
dotnet test --solution .\<solution>.slnx --configuration Release --no-build --no-restore
```

Then start a hardened Production configuration and deliberate invalid/missing variants. Confirm which conditions fail startup and which produce the documented warnings before deployment approval.

## .NET 11 container and hardware deployment gate

Before moving any generated deployment from .NET 10 to .NET 11, use the [container and CPU preflight](container-compatibility-net11.md). In particular, x86/x64 hosts must satisfy the .NET 11 x86-64-v2 baseline; do not apply x86 CPU flags to ARM64. Validate the actual host/virtual CPU exposed to containers, the image architecture, startup, non-root execution, loopback-only local publishing, persistent writable data/key/log mounts, and production-only trusted proxies and hosts. Treat a read-only production root filesystem as a deployment policy requiring separately mounted writable application paths, not as a property guaranteed by this development Compose file.

The repository selects `Microsoft.Testing.Platform` in `global.json`; its dedicated coverage script writes to `artifacts/test-results`. The .NET 11 VSTest artifact-base-directory breaking change does not automatically apply to these MTP runs. If a consumer switches to VSTest or runs tests inside a read-only container, provision a writable **test-only** artifact base directory. Do not make the deployed application filesystem broadly writable to accommodate test tooling.

Do not close the container validation gate solely because the base-image tags or digests are pinned. Capture the CI-generated scaffold smoke test, `/health/live` probe, release-image Trivy scan, SBOM, signed OCI digest, and attestation for the exact release candidate. Refresh both pinned image digests in coordination with the SDK baseline task and rerun validation if either digest changes.

## Rollback

Keep the last verified 2.x tag and its matching package (for example,
`v2.11.19` and `NetCoreApplicationTemplate.2.11.19.nupkg`). Once the 3.0
release branch merges, `main` contains .NET 11 even before publication.

Before migrating a generated application, retain its tested .NET 10 artifact
and a restorable database backup. Rehearse rollback with a copy of the data.
In particular, the old unique index on normalized provider name and provider
user ID can reject pairs that the new ordinal key allows. Check for collisions
under the old database collation before reverting the migration. Plan how to
preserve writes made after the backup. Reinstalling a template does not
reverse application or database changes.

Published NuGet versions and release evidence are immutable. If post-release
verification fails, preserve the failed package, tag, workflow and evidence,
stop further promotion, assess deprecation of the affected package, and ship a
corrected version through the full protected release process. Never overwrite
or repush the same public version.
