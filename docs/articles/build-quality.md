# Build Quality and Reproducibility

This repository uses a shared build policy so local development, CI validation, container builds, template packaging, and scaffolded consumer output follow the same baseline expectations.

## SDK and Test Runner Policy

The repository pins the .NET SDK and explicitly selects Microsoft.Testing.Platform through `global.json`.

Current policy:

```json
{
  "sdk": {
    "version": "11.0.101",
    "rollForward": "latestPatch",
    "allowPrerelease": false
  },
  "test": {
    "runner": "Microsoft.Testing.Platform"
  }
}
```

The pinned SDK feature band keeps local and CI builds aligned. `latestPatch` allows patch-level SDK servicing updates within the selected feature band without silently moving to a newer feature band.

The explicit test runner keeps repository tests and generated-project tests on Microsoft.Testing.Platform instead of relying on SDK inference. Test projects reference the standard `xunit.v3` package so its Microsoft.Testing.Platform integration remains active. Coverage uses `coverlet.MTP` through `scripts/Invoke-MtpCoverage.ps1`, keeping coverage arguments on the MTP extension path across Windows and Unix runners.

CI workflows use `actions/setup-dotnet` with `global-json-file: global.json` so the repository SDK policy remains the single source of truth.

## Central Package Management

NuGet package versions are centralized in `Directory.Packages.props` by enabling:

```xml
<ManagePackageVersionsCentrally>true</ManagePackageVersionsCentrally>
```

Project files should reference packages without inline `Version` attributes unless a documented exception is required.

This keeps package drift visible, makes dependency review easier, and ensures scaffolded consumer output can restore with the same package policy as the source repository.

## NuGet Lock Files

`RestorePackagesWithLockFile` is enabled for every project. Each project therefore keeps a `packages.lock.json` beside its project file, including projects emitted by the `dotnet new` template.

Repository, generated-scaffold, and Docker restores use `dotnet restore --locked-mode`. CI first verifies that every project has a lock file so a missing file cannot be silently generated during a supposedly locked restore. After an intentional dependency change, run `dotnet restore --force-evaluate`, review the lock-file diff, and commit it with the dependency update. Locked restore does not detect every stale lock file; [Reconcile Dependencies and Lock Files](dependency-reconciliation.md#what-locked-restore-does-not-catch) lists the exceptions.

## Package Source Mapping

The repository `nuget.config` and the `nuget.config` emitted into every generated scaffold clear inherited package sources, add only `nuget.org`, and use [package source mapping](https://learn.microsoft.com/nuget/consume-packages/package-source-mapping) to route every package ID (`*`) to that source. Restore therefore cannot resolve a package from a machine-level or user-level feed, even when one is configured outside the repository, which closes the dependency-confusion path that multiple sources would otherwise open. Lock files then record the exact versions that nuget.org supplied.

An application that adds a private feed must also add a `packageSource` mapping for that feed's package IDs, for example a company prefix such as `Contoso.*`. NuGet chooses the most specific matching pattern, so the private packages resolve from the private feed while every other package still resolves only from nuget.org. Do not remove the mapping to make a private feed work. Repository tests fail if either `nuget.config` adds another source or drops the `*` mapping.

## Shared Build Properties

Common build settings live in `Directory.Build.props`.

The shared policy includes:

- `TargetFramework` set to `net11.0`.
- Nullable reference types enabled.
- Implicit usings enabled.
- Centralized version metadata.
- Deterministic builds.
- Embedded debug symbols.
- Repository metadata for Source Link.
- .NET analyzers enabled.
- Code style enforcement during build.
- XML documentation generation.

## Deterministic Builds

The build policy enables deterministic output where appropriate:

```xml
<Deterministic>true</Deterministic>
<ContinuousIntegrationBuild Condition="'$(GITHUB_ACTIONS)' == 'true'">true</ContinuousIntegrationBuild>
<DebugType>embedded</DebugType>
```

CI also passes `/p:ContinuousIntegrationBuild=true` during release builds, template packing, scaffolded output validation, documentation builds, and container publish builds.

## Build Repeatability Verification

The `Build repeatability` CI job checks that these settings actually produce repeatable output. It provides the evidence for the OpenSSF Best Practices [`build_repeatable`](https://www.bestpractices.dev/en/criteria/1) criterion. The job runs `eng/Test-BuildRepeatability.ps1`, which makes two independent clean builds of the commit under test:

1. Clone the commit into a fresh directory. Each build has its own clone and never reuses the other's `bin/` or `obj/` output.
2. Restore the solution and the template project with `--locked-mode` into an empty NuGet package cache that only that build uses.
3. Build the solution in `Release` with `/p:ContinuousIntegrationBuild=true` and `--disable-build-servers`, then pack the template package.
4. Hash the outputs with SHA-256, then move the clone aside so the second build starts from a fresh clone at the same path.

Both builds use the same .NET SDK version, which comes from `global.json` and is recorded for each build, plus the same runner operating system and architecture, build configuration, lock files and build path. The job fails when anything within the scope below differs or is missing, or when either build used a different SDK version or lock file. It also fails when a project under `src/` or `tests/` produced no assembly in its own `bin/Release` directory in either build, so a project dropped from the solution cannot pass unnoticed. The clones use the repository's `origin` URL for Source Link with any user name, password or token removed, and logged commands mask URL credentials.

### Reproducibility Scope

| Output | Comparison | Gated |
|:---|:---|:---|
| Project-owned assemblies: `ProjectTemplate.Infrastructure.dll`, `ProjectTemplate.Web.dll` and `ProjectTemplate.Web.Tests.dll`, wherever they appear under `src/**/bin/Release` and `tests/**/bin/Release` | Bit for bit. Debug symbols are embedded, so the PDB is covered too. | Yes |
| Template package (`NetCoreApplicationTemplate.*.nupkg`) contents | Every entry path and entry content, after normalizing the random core-properties part name and relationship IDs | Yes |
| `packages.lock.json` files | Bit for bit | Yes |
| Raw template package bytes | SHA-256 of the whole `.nupkg` | No: reported only |

The job writes `build-repeatability-report.json` and `build-repeatability-report.md`, publishes both as the `build-repeatability-report` artifact, and adds the Markdown report to the job summary. The report records the commit, SDK version, operating system, architecture, build path, every compared hash and every expected difference.

A tagged release cannot publish unless `Build repeatability` passed for the tagged commit, because the template publishing workflow requires that check run alongside `Build validation`.

### Expected Differences

These differences are expected, and they are outside the gated scope:

- **Raw `.nupkg` bytes.** NuGet copies each zip entry's last-write time from the checked-out file, and every pack gets a randomly named core-properties part (`package/services/metadata/core-properties/<random>.psmdcp`) and random relationship IDs in `_rels/.rels`. Two clean packs therefore differ as archives even when every entry is identical. The verifier normalizes those two values and compares entry contents. Zip timestamps are archive metadata and are not part of any entry's content.
- **The build path.** `ProjectTemplate.Web.dll` embeds Razor-generated C# that contains the absolute path of each `.cshtml` file in `#line` and `#pragma checksum` directives. Roslyn embeds generated sources in the PDB, and `DebugType=embedded` places the PDB inside the assembly. `PathMap` and `ContinuousIntegrationBuild` remap the PDB's document paths but not that embedded source text. xunit.v3 also derives the namespace of the generated test entry point in `ProjectTemplate.Web.Tests.dll` from the project path. A rebuild at a different path therefore produces different bytes for those two assemblies, so both builds use the same build path, which is part of the declared environment. `ProjectTemplate.Infrastructure.dll` is identical even when the build path differs.
- **Release processing.** Package signing, Sigstore bundles, SBOMs, container images and release provenance are produced after the build by the release workflows. They contain signing times, certificates and transparency-log entries, so they are not build outputs and are not compared.
- **Third-party assemblies.** Assemblies copied from NuGet packages are not compiled by this repository. Their exact versions are pinned and compared through the lock files.
- **Non-distributed output.** Build logs, `obj/` intermediates and test results are not compared.

### Running It Locally

The verifier builds committed content only, so commit your changes first. Then run:

```powershell
./eng/Test-BuildRepeatability.ps1 -SelfTest
./eng/Test-BuildRepeatability.ps1 -WorkRoot D:\repeat
```

`-WorkRoot` must not exist or must be empty. Without it, the script uses a new directory under the system temporary folder. On Windows, use a short `-WorkRoot`, because the NuGet package cache sits inside it and deep paths can exceed the Windows path-length limit. The reports go to `artifacts/build-repeatability/` unless `-OutputRoot` says otherwise. Pass `-KeepWorkRoot` to keep both clones, their package caches and both packages for inspection.

Hashes from different operating systems, architectures or SDK patch versions are not expected to match. The guarantee is that one declared environment always produces the same output.

## Source Link

Source Link support is configured with repository metadata and the `Microsoft.SourceLink.GitHub` package.

Project files that produce assemblies should include:

```xml
<PackageReference Include="Microsoft.SourceLink.GitHub" PrivateAssets="all" />
```

The CI checkout uses full history with `fetch-depth: 0` for build jobs that need repository metadata.

## Analyzer and Formatting Policy

Analyzer severity and code-style preferences are defined in `.editorconfig`.

CI enforces formatting with:

```powershell
dotnet format ./NetCoreApplicationTemplate.slnx --verify-no-changes --verbosity minimal
```

Analyzer settings are intentionally production-oriented but not configured as global warnings-as-errors. This allows the template to remain practical while still surfacing reliability, security, performance, usage, code-quality, and style issues during builds and IDE development.

## Release Build Quality Gates

Before a release, the expected validation path is:

```powershell
dotnet build --configuration Release --no-restore /p:ContinuousIntegrationBuild=true
dotnet format ./NetCoreApplicationTemplate.slnx --verify-no-changes --verbosity minimal
dotnet test --configuration Release --no-build --verbosity normal /p:ContinuousIntegrationBuild=true
dotnet pack ./eng/NetCoreApplicationTemplate.Template.csproj --configuration Release --output ./artifacts/template-package /p:ContinuousIntegrationBuild=true
```

The CI workflow additionally:

- Runs dependency review on pull requests.
- Generates coverage reports.
- Enforces the configured global and security-critical coverage thresholds.
- Runs CodeQL analysis.
- Packs and installs the template package.
- Scaffolds a consumer project.
- Verifies expected scaffolded files and excluded maintainer files.
- Builds and tests scaffolded output on Linux and Windows for pull requests, and on Linux, Windows, and macOS for release tags.
- Builds and tests all six supported `authProvider` / `dbProvider` combinations on Linux.

The stable-release workflow additionally builds the production container, exports and scans the exact image archive,
and enforces the HIGH/CRITICAL Trivy threshold before the protected NuGet publication job can start. Successful
container publication later consumes that retained archive rather than rebuilding it.

### Template Option Matrix

The template supports two authentication choices (`cookie`, `none`) and three database choices (`sqlite`, `sqlserver`, `none`). CI validates the complete six-combination cross product on Linux in addition to the default cross-platform smoke test.

Every matrix entry:

- Packs and installs the template package.
- Generates `ContosoSecurityPortal` with the selected authentication and database options.
- Validates the generated scaffold against `eng/scaffold-manifest.default.json`.
- Runs `eng/Assert-TemplateOptionScaffold.ps1` to verify authentication, fallback-authorization, data-provider, connection-string, and migration-content expectations.
- Verifies generated package lock files.
- Restores with locked mode, builds in Release configuration, and runs the generated tests.

The supported combinations and their option-specific expectations are defined in
`eng/template-option-matrix.json` and published in the [Template Option Support Matrix](template-option-matrix.md).

The matrix is intentionally Linux-only because the default `cookie` + `sqlite` scaffold retains Linux and Windows
coverage for every pull request and adds macOS coverage for release tags. Runtime-heavy Docker build, Compose, and
health-probe validation also remains on that representative default Linux smoke path rather than running for every
option combination.

Matrix concurrency is capped at three entries and every matrix job has a 20-minute timeout. This bounds runner pressure and prevents a single stalled combination from extending CI indefinitely while still allowing the six combinations to complete in parallel waves.

## Scaffolded Output

The generated template intentionally includes:

- `.editorconfig`
- `global.json`
- `Directory.Build.props`
- `Directory.Packages.props`

These files are part of the consumer build contract because package versions and build quality settings are centralized at the repository root.

The scaffolded `global.json` retains the repository's explicit Microsoft.Testing.Platform selection, and the generated test project uses `xunit.v3` under that runner.

## Coverage Policy

The CI coverage gate requires at least 75% repository line coverage as a minimum safety net. CI enforces the threshold through `COVERAGE_THRESHOLD` in `.github/workflows/ci.yml`, and it applies to the repository as a standing policy rather than to a particular release. Contract-level integration tests protect advertised runtime behavior directly, while the global threshold prevents broad coverage regression without forcing low-value tests. Historical note: this 75% threshold was originally documented as the v1.0.2 coverage gate.

Security-critical files also have a stricter file-level coverage gate. This second gate exists because global line coverage can hide concentrated risk in files responsible for error handling, request classification, identity resolution, audit attribution, security headers, forwarded headers, rate limiting, and persistence normalization.

The protected file list is maintained in:

```text
eng/security-critical-coverage.json
```

The CI assertion script is:

```text
eng/Assert-SecurityCriticalCoverage.ps1
```

The per-file gate evaluates ReportGenerator's generated Cobertura output and fails CI with actionable file-level messages when a protected file falls below its configured line or branch threshold.

The per-file gate is stricter than the repository gate by construction:

| Setting | Value | Rule |
|:---|:---|:---|
| `defaultMinimumLineCoverage` | 75% | Applies to protected files without an explicit line floor. Must not be below the repository line gate (`COVERAGE_THRESHOLD`). |
| `defaultMinimumBranchCoverage` | 60% | Applies to protected files without an explicit branch floor. The repository gate has no branch threshold, so this is the only branch floor. |
| Per-file `minimumLineCoverage` | Optional | Must not be below the repository line gate. |
| Per-file `minimumBranchCoverage` | Optional | Must not be below `defaultMinimumBranchCoverage`. |

CI passes `COVERAGE_THRESHOLD` to the script as `-RepositoryLineCoverageThreshold`, and the script fails when any effective line floor is below it or when a per-file branch floor is below the default. This keeps a protected file from silently carrying a weaker requirement than an unprotected one. Run the script without `-RepositoryLineCoverageThreshold` for a local diagnostic report that skips the floor check.

Protected files should be added when they control security, trust boundaries, request identity, safe failure, audit attribution, or persistence safety. Raising a file above the defaults is encouraged where tests support it. Lowering a protected threshold, including the defaults, is a quality-gate change and should include a reason in the pull request.


## Runner Egress Policy

CI hardens the build, smoke-test, upgrade-test and option-matrix jobs with [Harden-Runner](https://github.com/step-security/harden-runner). The policy is driven by the `EGRESS_POLICY` workflow environment variable and defaults to `block`, so outbound calls outside the applicable allow-list fail the job. Pull-request, push, tag and ordinary manual runs all use block mode unless a maintainer explicitly selects the diagnostic `audit` override.

`ci.yml` also carries the allow-lists the jobs are expected to need:

| Variable | Used by | Covers |
|:---|:---|:---|
| `ALLOWED_ENDPOINTS_DOTNET` | Build validation, build repeatability, template option matrix | GitHub Actions infrastructure, the .NET SDK installer including its `aka.ms` redirect, and NuGet restore |
| `ALLOWED_ENDPOINTS_SMOKE` | Template smoke test, template upgrade test | The same endpoints, plus the container registries used by the scaffolded Docker build and Compose run, and GitHub Container Registry for the pinned OWASP ZAP image ([Dynamic Application Security Testing](dynamic-application-security-testing.md)) |

The SQL Server validation workflow, `provider-integration-validation.yml`, also blocks by default and carries its own shorter allow-list. It has the same manual `audit` override.

The two package consumer jobs in `publish-template-package.yml` always block. Their `ALLOWED_ENDPOINTS_CONSUMER` list is a copy of `ALLOWED_ENDPOINTS_DOTNET`, so change both together. The published-package job also allows the two NuGet search hosts, because `dotnet new install` queries them when it installs from NuGet.org.

Docker Hub redirects image downloads to one of several storage hosts, so a run can pass without using all of them. Keep every Docker Hub host in the list even if recent runs did not call it.

Every listed host must resolve. Harden-Runner stops when one does not, which turns blocking off while the job still passes. Build validation, the Linux smoke test and the package consumer jobs therefore request an unlisted host and fail if it is reachable.

Harden-Runner enforces these lists in the default block mode. Audit mode records outbound calls without blocking them and therefore must be used only as a temporary diagnostic override, not as a way to make a failing change pass.

Keep both lists as folded (`>-`) YAML scalars so each entry is separated by a space. The Harden-Runner agent splits `allowed-endpoints` on spaces only. A newline-separated (`|`) list reaches the agent as a single malformed entry, so only the first host is allowed and every other endpoint is blocked.

When a legitimate dependency or runner change is blocked:

1. Keep the failing block-mode run as evidence of the exact job and connection that was denied.
2. Dispatch the same commit manually with `egress_policy` set to `audit` so Harden-Runner can record the attempted calls without relaxing the checked-in default.
3. Compare the Harden-Runner insights from both runs and identify the exact required `host:port` and the step or dependency that consumes it.
4. Add only that endpoint to the narrowest applicable list, with a nearby comment naming its consumer. Do not add a wildcard CDN or unrelated domain merely because it appeared in audit output.
5. Rerun the complete workflow in block mode and require every cross-platform smoke-test and option-matrix job to pass before merging.

Harden-Runner enforces block mode on the Linux, Windows, and release-only macOS runners, so the cross-platform
smoke-test legs are covered by `ALLOWED_ENDPOINTS_SMOKE`. A green block-mode run can still record denied lookups:
certificate revocation checks (DigiCert, Sectigo, Microsoft and Symantec OCSP/CRL hosts), NuGet search
(`azuresearch-*.nuget.org`), Windows connectivity probes, and macOS system services. None of them is needed for the
CI build, so they are deliberately left off the lists. Do not allow-list a denied lookup unless a required job actually
fails without it.

## Dependency Upgrade Policy

Dependency updates should be reviewed by impact level.

| Update Type | Review Expectation |
|:------------|:-------------------|
| Security updates | Review and merge promptly after CI passes unless the update causes a documented compatibility break. |
| Patch updates | Prefer merging after CI, template smoke tests, and dependency review pass. |
| Minor updates | Review release notes, then merge after CI and smoke tests pass. |
| Major updates | Treat as compatibility work. Review release notes, migration guides, runtime behavior, and scaffolded output before merging. |
| Runtime-sensitive updates | Manually review authentication, EF Core, middleware, logging, telemetry, container, and workflow dependencies even for patch or minor updates. |

Dependabot groups related dependencies where practical, but grouped dependency pull requests still require human review before merging.

## Version and Release Notes

The repository version is centralized in build metadata. Release notes should identify any change that affects:

- SDK feature-band policy.
- Target framework.
- Central package management.
- Analyzer severity.
- CI quality gates.
- Template scaffolded build files.
- Dependency policy.

After `v1.0.0`, changes to these items should be treated as release-surface changes because they can affect downstream generated applications.
