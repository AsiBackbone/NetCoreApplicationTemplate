# Evaluate the Template Independently

This guide is for a reviewer who wants to check what NCAT claims instead of taking the project's word for it. You will identify exactly what you are reviewing, reproduce a version comparison and the access tests, and record anything that differs from the expected result. The [claims table](#claims-and-evidence) then links each main claim to its evidence, or says that it is unverified.

It covers the 3.0.0 candidate on the `release/3.0.0` branch. The expected results were recorded on Linux x64 on 2026-12-24.

## Three kinds of assurance

Keep these apart in your report. None of them replaces another.

| Kind | Who provides it | What it tells you | What it does not tell you |
|:---|:---|:---|:---|
| **Automated result** | A script or CI run in this repository | The stated check passed for one commit in one environment | Whether the check is the right one. The project wrote both the code and the test |
| **Independent review** | Someone outside the project, such as you | A person examined the claims and evidence, within a stated scope | Whether a particular application is safe to deploy |
| **Deployment approval** | The owner of the generated application | The owner accepts the risk of one application in one environment | Anything about other applications or later versions |

Running the steps below reproduces automated results. It becomes an independent review when you also judge whether the checks support the claims, and record that judgment. As of 2026-12-24, this repository records no independent review, penetration test, or certification of NCAT.

## 1. Prepare a clean environment

Use a new virtual machine or container, so that existing templates, NuGet settings, and environment variables do not affect the results. You need:

- .NET SDK 11.0.101 or a later 11.0.1xx patch;
- PowerShell 7.4 or later, Git, and `curl`; and
- access to GitHub and NuGet.org.

Run all commands in PowerShell, in one session unless a step says otherwise. Start in a new, empty directory. Stop on a failed command and record the failure before continuing. Use a fresh directory for each review so an old package, installed template, or comparison report cannot be mistaken for this run's output.

```powershell
git clone --branch release/3.0.0 https://github.com/AsiBackbone/NetCoreApplicationTemplate.git
Set-Location NetCoreApplicationTemplate
```

To repeat an earlier review, also check out the commit it recorded.

## 2. Identify the SDK and the package

Choose one package source. For a locally packed candidate, check out the commit under review. For a published release, check out the corresponding tag (for example, `git switch --detach v3.0.0`) **before** recording the commit and SDK. Run these checks for either source:

```powershell
git rev-parse HEAD
git status --porcelain
dotnet --version
$PSVersionTable.PSVersion.ToString()
git --version
```

Expected: `git status` prints nothing and `dotnet --version` prints 11.0.101 or a later 11.0.1xx patch.

**Local candidate.** Version 3.0.0 was not on NuGet.org when this guide was written. To evaluate it from source, pack the checked-out commit:

```powershell
dotnet pack ./eng/NetCoreApplicationTemplate.Template.csproj --configuration Release --output ./artifacts/template-package
$package = (Resolve-Path ./artifacts/template-package/NetCoreApplicationTemplate.3.0.0.nupkg).Path
```

**Published release.** After 3.0.0 is published, use this block instead of packing locally:

```powershell
dotnet package download NetCoreApplicationTemplate@3.0.0 --output packages
$package = (Resolve-Path ./packages/netcoreapplicationtemplate/3.0.0/netcoreapplicationtemplate.3.0.0.nupkg).Path
dotnet nuget verify --all $package
```

**For either source**, record the file hash alongside the commit and tool versions:

```powershell
(Get-FileHash -Algorithm SHA256 $package).Hash
```

The hash identifies the exact file used in this review. A locally packed file is unsigned, and [two packs of the same commit can differ as files](build-quality.md#expected-differences). The comparison script labels any path supplied through `$package` as a local file, even when you downloaded it. Retain the verification output separately for a published release.

## 3. Reproduce the comparison

First compare two published packages. Their contents cannot change, so your result should match exactly:

```powershell
./eng/Compare-TemplateVersions.ps1 -Original 2.11.15 -Candidate 2.11.17 -OutputRoot ./artifacts/evaluation/published
```

Expected in `artifacts/evaluation/published/report.md`:

| Item | Expected |
|:---|:---|
| Source of both packages | NuGet.org, signature verified |
| 2.11.15 scaffold tree | `2451f4a8349f375493170dae3511b342742c96c0` |
| 2.11.17 scaffold tree | `6d54e193f67f60df0459af0cbdb7d0248d46abd4` |
| Files | 0 added, 0 deleted, 3 edited: `Directory.Build.props`, `Dockerfile`, and the test project's `packages.lock.json` |

The scaffold tree is a Git tree ID after line-ending normalization. The expected IDs above use Git's SHA-1 object format.

Then compare the latest published 2.x package with the candidate:

```powershell
./eng/Compare-TemplateVersions.ps1 -Original 2.11.17 -Candidate $package -Patch -OutputRoot ./artifacts/evaluation/candidate
```

Expected in `artifacts/evaluation/candidate/report.md`: the original has the same 2.11.17 tree as above, the candidate is version 3.0.0, and the scaffold manifest line says `candidate passed`. The number of changed files is not fixed, because the candidate can change until it is released. Record it, and check the listed changes against the [2.x to 3.0 migration guide](v2-to-v3-migration.md).

The script generates each scaffold twice and stops if the two runs differ. See [Compare Two Template Versions](template-packaging.md#compare-two-template-versions) for its other stop conditions.

## 4. Reproduce the access tests

```powershell
./eng/Test-PublicFeatureExample.ps1 -PackagePath $package
```

The script generates a cookie/SQLite application, adds one public page from the [public feature tutorial](public-feature-tutorial.md), and tests who can reach what. Expected output:

```text
Passed: the tutorial matches the example files
Passed: the example is not in the package or the default scaffold
Passed: all four access tests
Passed: all tests of the application with the example
Passed: Turning off the fallback policy is detected by Notices_ArePublic_OnlyForGet, ProtectedPage_RedirectsAnonymousVisitorToLogin
Passed: Replacing [AllowAnonymous] with [Authorize] is detected by Notices_AreShown_ToAnonymousVisitor
Public feature example test passed.
```

The last two checks break the access rules on purpose. They show that the tests can fail.

## 5. Check the responses yourself

The tests in step 4 belong to the project. This step checks the main behavior without them. Generate an application outside the checkout, with its own template hive:

```powershell
Set-Location ..
$hive = Join-Path $PWD 'ncat-review-hive'
dotnet new install $package --debug:custom-hive $hive
dotnet new netcoreapp-template --name NcatReview --skipRestore true --debug:custom-hive $hive
Set-Location NcatReview
dotnet restore NcatReview.slnx --locked-mode
dotnet build NcatReview.slnx --configuration Release --no-restore
dotnet test --solution NcatReview.slnx --configuration Release --no-build --no-restore
dotnet run --project src/NcatReview.Web --configuration Release --no-build --launch-profile http
```

The restore, build, and tests should succeed with no failed tests. Record the test count. The build warns that it cannot find a Git repository, which is expected here.

While the application runs, send these requests from a second terminal:

```powershell
curl -i http://localhost:5195/
curl -i http://localhost:5195/not-a-page
curl -i -X POST http://localhost:5195/
curl -i http://localhost:5195/Account/Login
curl -i http://localhost:5195/health/live
curl -i http://localhost:5195/health/ready
```

| Request | Expected response |
|:---|:---|
| `GET /` | `302` to `/Account/Login?ReturnUrl=%2F` |
| `GET /not-a-page` | `302` to `/Account/Login?ReturnUrl=%2Fnot-a-page` |
| `POST /` | `302` to `/Account/Login?ReturnUrl=%2F` |
| `GET /Account/Login` | `200`. The page says that no sign-in provider is configured |
| `GET /health/live` | `200` with the body `Healthy` |
| `GET /health/ready` | `503` with the body `Unhealthy`, because the database has not been created |

The first four responses must carry the eight default headers in the [security header contract](security-headers.md#v10-security-header-contract). The health responses carry only `X-Content-Type-Options` from that list.

Stop the application with `Ctrl+C`. Save the report and any supporting evidence outside the disposable directory before removing it.

## Claims and evidence

These are the main claims in the [README](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/README.md). The **Basis** column says how far you can rely on each one:

- **Reproduced here**: steps 3 to 5 check it directly.
- **Automated**: the project's tests or CI check it. Read the linked evidence, or run it yourself, before you rely on it.
- **Unverified**: an assumption or a judgment. This repository has no evidence that settles it.

The test classes are part of the generated application, so step 5 runs them. CI results are on the [workflow runs page](https://github.com/AsiBackbone/NetCoreApplicationTemplate/actions/workflows/ci.yml?query=branch%3Arelease%2F3.0.0). Use the run for the commit you recorded.

### Access and request protection

| Claim | Basis | Evidence | Limits |
|:---|:---|:---|:---|
| Pages and endpoints require sign-in unless marked otherwise | Reproduced here | Steps 4 and 5; [FallbackAuthorizationPolicyTests]; [GeneratedSecurityPostureTests] | Default `cookie` option only. Static files are served before this check |
| Anonymous access is explicit and tested | Reproduced here | Step 4; [endpoint classification](authorization.md#endpoint-access-classification) | The application owner must classify and test new endpoints |
| `--authProvider none` leaves unmarked endpoints public | Automated | [GeneratedSecurityPostureTests], run by CI for all [six option combinations](template-option-matrix.md) | None beyond the generated defaults |
| The template includes no accounts or working sign-in | Reproduced here | Step 5, login page; [Authentication](authentication.md) | Adding sign-in is the application owner's decision |
| External sign-in works with OAuth, OpenID Connect, and SAML | Automated | [ExternalProtocolSuccessTests]; [ExternalProtocolBoundaryTests] | The tests simulate the provider. Real providers are unverified |
| Security headers are sent by default | Reproduced here | Step 5; [SecurityHeadersTests] | `/health` and `/metrics` get only `X-Content-Type-Options` |
| State-changing MVC requests need an antiforgery token | Automated | [AntiforgeryTests]; [CsrfBoundaryTests] | Review each endpoint type you add |
| Rate limiting is on by default | Automated | [RateLimitingTests]; [Rate Limiting](rate-limiting.md) | Suitable limits for real traffic are unverified |
| Forwarded headers are accepted only from trusted proxies | Automated | [ForwardedHeadersTests]; [ForwardedHeadersTrustDiagnosticsTests] | Your proxy addresses must be configured |
| Startup fails outside Development without explicit `AllowedHosts` | Automated | [StartupSecurityPostureExtensionsTests] | An opt-out exists and logs a warning |

### Application foundations

| Claim | Basis | Evidence | Limits |
|:---|:---|:---|:---|
| Error responses do not reveal exception details | Automated | [ErrorHandlingPipelineTests] | Covers the central handler, not messages your code returns |
| Request logs omit user names, IP addresses, and query strings by default | Automated | [AuditAndLoggingPrivacyDefaultsTests]; [RequestLoggingPrivacyTests] | Messages logged by your own code are not covered |
| Data changes are audited through EF Core | Automated | [ApplicationAuditAccountabilityTests]; [Data Access](data-access.md) | Changes made outside the EF Core save pipeline are not covered |
| SQL Server works with the data layer | Automated | [Provider validation](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/eng/provider-validation/README.md), a separate CI workflow | You must create and review SQL Server migrations |
| Health endpoints report liveness and readiness | Reproduced here | Step 5; [HealthCheckTests] | Readiness does not confirm that migrations were applied |
| Telemetry is collected and not exported by default | Automated | [OpenTelemetryTests]; [Telemetry](telemetry.md) | Your collector and its data handling are not covered |
| Browser pages follow WCAG 2.2 AA practices | Automated in part | [AccessibilityTests]; [Accessibility](accessibility.md) | Automated tests cannot prove conformance. Manual testing is needed |

### Template, upgrades, and supply chain

| Claim | Basis | Evidence | Limits |
|:---|:---|:---|:---|
| The same package and inputs generate the same application | Reproduced here | Step 3 | Compared after normalizing line endings |
| Maintainer files are not in the generated application | Reproduced here | Step 3, scaffold manifest; [manifest rules](template-packaging.md#golden-scaffold-manifest) | The manifest covers the default options |
| All six option combinations restore, build, and pass tests | Automated | [Option matrix](template-option-matrix.md); CI jobs named `Template options` | Pull requests run this on Linux |
| A customized application can be upgraded without losing its changes | Automated | [Upgrade test](template-packaging.md#test-an-upgrade-with-local-customizations); [upgrade guide](upgrade-generated-application.md) | One application with five known customizations |
| Stale dependencies and lock files can be found | Automated | [Dependency reconciliation](dependency-reconciliation.md#what-locked-restore-does-not-catch) | Locked restore alone misses some cases |
| Builds are repeatable | Automated | [Repeatability check](build-quality.md#build-repeatability-verification) | Same SDK, operating system, architecture, and build path |
| A dynamic scan finds no unaccepted Medium or High alerts | Automated | [ZAP scan and its limits](dynamic-application-security-testing.md#limits-of-the-assurance) | Unauthenticated, loopback only, low strength |
| Line coverage is at least 75% | Automated | CI job `Build validation` | Coverage shows that code ran, not that it is correct |
| Releases carry signatures, SBOMs, and provenance | Unverified for 3.0.0 | [Release assets](container-publish.md#consumer-evidence-verification) | These exist only after publication. Then follow the linked steps |

### Unverified assumptions

Do not report these as confirmed because the steps above passed.

| Assumption | Why it is unverified |
|:---|:---|
| NCAT is "production-oriented" | This is a design goal and a judgment, not a measurable result |
| The template has no undiscovered vulnerabilities | Tests and scans find only what they look for |
| The published 3.0.0 package will match the candidate | It does not exist yet. The [release readiness record](release-readiness-300.md#gates-that-remain-open-until-publication) lists the open gates |
| The defaults suit your traffic, data, and threats | No load test or application-specific threat analysis is recorded |
| Sign-in works with your identity provider | Tests use simulated providers |
| The application is secure behind your proxy, TLS, and hosting | CI runs it only on local runners |
| The OpenSSF badge and scorecard show independent review | The Best Practices badge is a self-assessment, and Scorecard is an automated scan |

## What the application owner must still do

A successful evaluation of the template does not approve an application built from it. The owner remains responsible for:

- choosing and testing the sign-in provider, roles, and permissions;
- classifying every endpoint the application adds;
- secrets, Data Protection keys, TLS, proxies, and network exposure;
- database migrations, backups, and data retention;
- logging, monitoring, and incident response;
- threat analysis, security testing, and accessibility testing of the finished application; and
- later updates, because a new template version never changes an existing application.

The [Production Deployment Checklist](production-deployment-checklist.md) covers these in detail. Completing it is part of the owner's approval, not part of this evaluation.

## Record your findings

Copy this template into your report. Fill in every row, including the ones that match. Use one of these results:

- **Match**: you ran the step and saw the expected result.
- **Deviation**: you ran the step and saw something else. Describe it, however small.
- **Not run**: say why. Do not record it as a match.

```markdown
# NCAT evaluation findings

- Reviewer and affiliation:
- Relationship to the project (none, contributor, user, other):
- Date:
- Scope reviewed:

## Versions

| Item | Observed |
|:---|:---|
| Repository commit | |
| Package version and source (packed locally or NuGet.org) | |
| Package SHA-256 | |
| .NET SDK | |
| PowerShell | |
| Git | |
| Operating system and architecture | |

## Results

| Step | Expected | Observed | Result |
|:---|:---|:---|:---|
| 2. Checkout | No uncommitted changes | | |
| 3. Published comparison | 0 added, 0 deleted, 3 edited; both scaffold trees match the guide | | |
| 3. Candidate comparison | Version 3.0.0; manifest `candidate passed` | | |
| 4. Access tests | Six `Passed` lines, then `Public feature example test passed.` | | |
| 5. Restore, build, and tests | All succeed; no failed tests | | |
| 5. `GET /` | `302` to login | | |
| 5. `GET /not-a-page` | `302` to login | | |
| 5. `POST /` | `302` to login | | |
| 5. `GET /Account/Login` | `200`; no provider configured | | |
| 5. `GET /health/live` | `200`, `Healthy` | | |
| 5. `GET /health/ready` | `503`, `Unhealthy` | | |
| 5. Security headers | Eight on the first four responses; one on health responses | | |

## Deviations

For each one: the step, the exact command and output, whether it happens again, and the likely cause if known.

## Claims reviewed

| Claim | Evidence examined | Does the evidence support it? | Notes |
|:---|:---|:---|:---|
| | | Yes / In part / No / Not examined | |

## Limitations

- Steps not run, and why:
- Options, platforms, and claims not examined:
- Assumptions that remain unverified:

## Conclusion

- Automated results reproduced:
- Reviewer's own judgment, within the scope above:
- This report is not a deployment approval, certification, or penetration test.
```

Before you share the report, remove credentials, private paths, and internal host names. Report reproducible defects and documentation errors as a [GitHub issue](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/new/choose). Report a suspected vulnerability only through the private process in the [Security Policy](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/SECURITY.md).

[AccessibilityTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/AccessibilityTests.cs
[AntiforgeryTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/AntiforgeryTests.cs
[ApplicationAuditAccountabilityTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/ApplicationAuditAccountabilityTests.cs
[AuditAndLoggingPrivacyDefaultsTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/AuditAndLoggingPrivacyDefaultsTests.cs
[CsrfBoundaryTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/CsrfBoundaryTests.cs
[ErrorHandlingPipelineTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/ErrorHandlingPipelineTests.cs
[ExternalProtocolBoundaryTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/ExternalProtocolBoundaryTests.cs
[ExternalProtocolSuccessTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/ExternalProtocolSuccessTests.cs
[FallbackAuthorizationPolicyTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/FallbackAuthorizationPolicyTests.cs
[ForwardedHeadersTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/ForwardedHeadersTests.cs
[ForwardedHeadersTrustDiagnosticsTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/ForwardedHeadersTrustDiagnosticsTests.cs
[GeneratedSecurityPostureTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/GeneratedSecurityPostureTests.cs
[HealthCheckTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/HealthCheckTests.cs
[OpenTelemetryTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/OpenTelemetryTests.cs
[RateLimitingTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/RateLimitingTests.cs
[RequestLoggingPrivacyTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/RequestLoggingPrivacyTests.cs
[SecurityHeadersTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/SecurityHeadersTests.cs
[StartupSecurityPostureExtensionsTests]: https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/tests/ProjectTemplate.Web.Tests/StartupSecurityPostureExtensionsTests.cs
