# .NET 11 Baseline and Release Isolation

Issue [#739](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/739)
establishes the first reversible 3.0 development baseline. This is validation
work, not release approval.

## Branch and release strategy

The .NET 11 work remains on `release/3.0.0`. The `main` branch continues to be
the independently serviceable 2.x/.NET 10 line. Follow-up 3.0 work should target
the release branch and must not be merged to `main`, tagged, published, or used
to replace the 2.x support markers until the migration tracker is complete and
a maintainer records the release decision.

Rollback is intentionally simple: abandon or revert changes on
`release/3.0.0` and continue servicing 2.x from `main`. Existing generated
applications are unaffected because installing a newer template never rewrites
an application that was already generated.

## Baseline

| Surface | 3.0 preview baseline |
|:---|:---|
| SDK | 11.0.101, pinned by `global.json` |
| Target framework | `net11.0` |
| Language | C# 15 |
| Package version | `3.0.0-preview.1` |
| Test runner | Microsoft Testing Platform with Microsoft.NET.Test.Sdk 18.12.0 |
| Local tools | DocFX 2.81.0 and ReportGenerator 5.6.1 |
| Build container | `mcr.microsoft.com/dotnet/sdk:11.0.101@sha256:6a14ece77c00a311b43289dd63ba7ae5aec70242374648fb9c32e629a1434f7d` |
| Runtime container | `mcr.microsoft.com/dotnet/aspnet:11.0.1@sha256:ec42ae2b180bd5ac1bb71d9aa746edacde13428a75ebc4d859917742a63edc30` |

GitHub Actions installs the SDK from `global.json`, so workflow jobs and local
builds share the same feature-band authority. The local tool manifest cannot
consume NuGet Central Package Management; its two tool versions remain pinned
in the required `.config/dotnet-tools.json` format. Original baseline validation
used SDK 11.0.100; the current repository pin is SDK 11.0.101.

## Dependency alignment

Project dependency versions remain centralized in `Directory.Packages.props`.
Shared framework, language, version, restore, analyzer, warnings-as-errors,
Source Link and deterministic-build parameters remain centralized in
`Directory.Build.props`; individual project files do not redeclare them.

The framework-coupled packages advanced to their stable .NET 11 releases:

- ASP.NET Core authentication, MVC testing and OpenAPI packages: 11.0.1.
- Entity Framework Core runtime, design, tools, SQLite and SQL Server packages:
  11.0.1.
- Microsoft.Extensions options configuration integration: 11.0.1.
- Microsoft.Bcl.Cryptography, System.Drawing.Common and
  System.Security.Cryptography.Pkcs: 11.0.1.
- GitHub OAuth and Serilog integrations remain at their independently versioned
  11.0.0 packages; Source Link remains 11.0.100.

`Microsoft.Bcl.Cryptography` is centrally pinned because transitive dependencies
still request older versions, including 10.0.2. The pin holds the resolved graph
at the patched 11.0.1 version; the project lock files record it as
`CentralTransitive`.

`Microsoft.Extensions.Configuration.Abstractions` is no longer a direct
reference. .NET 11's NuGet pruning analysis identified it as automatically
available and raised NU1510 under warnings-as-errors. Removing the redundant
reference keeps the dependency graph intentional.

Asp.Versioning.Mvc 10.2.1, Sustainsys.Saml2.AspNetCore2 2.11.1, OpenTelemetry
1.21.0, the test stack, SQLitePCLRaw and the remaining Serilog packages were not
changed merely because the framework major changed. Locked restore, compilation
and generated tests provide compatibility evidence for those retained versions.
The original #744 baseline did not include OpenAPI. Issue #779 deliberately
introduces native OpenAPI; its own locked restore, runtime and generated
contract evidence is required before release approval.
The [API versioning compatibility review](api-versioning.md#net-11-compatibility)
records the scope and regression gates for issue #744.

The repository and generated `nuget.config` files still map every package ID
exclusively to nuget.org. No new feed or package family required a mapping
change. Dependabot's framework groups now track the .NET 11 line and continue to
ignore the next framework major until a separate migration is approved.

## Validation evidence

The original baseline validation on 2026-12-02 used SDK 11.0.100 and the then-current stable NuGet dependencies; this is historical evidence for that baseline, not validation of the 11.0.1 servicing update:

- Locked solution and template-project restores completed without NU1107,
  NU1605, audit warnings or other restore warnings.
- The repository Release build completed with zero warnings and zero errors.
- All 633 repository tests passed.
- Coverage remained above the enforced gates: 98.98% filtered line coverage
  and 92.36% branch coverage, with every security-critical namespace above its
  dedicated line and branch thresholds.
- DocFX restored and generated the API/site output without loading project
  analyzers; the rendered-site, API-reference, metadata and published-reference
  validators all passed.
- A `3.0.0-preview.1` package was packed, installed into an isolated template
  hive, and used to generate the complete auth/database matrix.
- All six generated applications passed scaffold-manifest checks, option-specific
  checks, lock-file checks, locked restore, zero-warning Release build and tests:

| Authentication | Database | Tests |
|:---|:---|---:|
| cookie | sqlite | 455 |
| cookie | sqlserver | 450 |
| cookie | none | 455 |
| none | sqlite | 455 |
| none | sqlserver | 450 |
| none | none | 455 |

The generated matrix executed 2,720 tests with no failures or skips. This
exercises retained SAML, logging, telemetry, EF Core providers, authentication,
data-disabled and authentication-disabled paths from the packaged artifact, not
only the repository source tree.

All nine Dependency-Check suppressions were revalidated against the current
central versions. The Source Link false-positive selector now targets 11.0.100;
the eight OpenTelemetry selectors remain exact for 1.21.0. None is expired or in
its review window, and the 2027-02-28 expiries were preserved rather than
renewed.

This evidence establishes the baseline only. Container-runtime, platform,
security-behavior, release-artifact and final release-readiness work remains in
the dependent issues coordinated by #748.
