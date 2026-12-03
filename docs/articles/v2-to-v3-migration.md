# Migrate a 2.x Generated Application to 3.0

Version 3.0 moves the generated baseline to .NET 11 and makes deployment security posture more explicit. Installing the 3.0 template does not update an existing application; apply and review these changes in the consuming repository.

## Central build and dependency baseline

Move shared SDK build parameters to the repository-root `Directory.Build.props` and package versions to `Directory.Packages.props`. The 3.0 generated baseline targets `net11.0`, uses C# 15, enables nullable reference types, implicit usings, analyzers, warnings-as-errors, deterministic builds, locked restore, and Central Package Management. Do not copy versions or these shared build parameters into individual project files.

Pin SDK 11.0.100 in `global.json`, refresh every `packages.lock.json` with the approved central versions, and validate with locked restore before building.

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
