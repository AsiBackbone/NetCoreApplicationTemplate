# Changelog

All notable changes to this project are documented in this file.

This project follows Semantic Versioning using the format `MAJOR.MINOR.PATCH`.

## 3.0.1 - 2027-01-02

### Changed

* Refreshed the digest-pinned .NET SDK 11.0.101 and ASP.NET Core 11.0.1 container
  images. The runtime image now includes Ubuntu glibc `2.43-2ubuntu2.9`.
* Updated the Serilog packages (#858). `Serilog.Sinks.File` 8.0.0 now always flushes
  the log file after a `Fatal` event.
* Updated the OpenTelemetry packages to 1.22.0 (#859).
* Updated `Sustainsys.Saml2.AspNetCore2` to 2.12.0, which accounts for clock skew in
  token replay protection, and `AspNet.Security.OAuth.GitHub` to 11.0.1 (#861).
* Updated Source Link to 11.0.101 (#857) and the test packages (#860).

## 3.0.0 - 2027-01-02

### Changed

* Excluded local ASP.NET Core Data Protection key rings from the template package
  and generated applications. Packing a checkout after running its tests could
  include a development key.
* Removed an unused .NET 10 runtime stage from the generated Dockerfile. The
  built image is unchanged.
* Removed the release checklist step that required a full-platform manual CI run.
  macOS still runs only for release tags (#746).
* Excluded repository validation and template packaging properties from
  generated applications' Directory.Build.props (#809).
* Updated the .NET 11 baseline to SDK 11.0.101, .NET/ASP.NET Core runtime 11.0.1,
  aligned Microsoft framework packages 11.0.1, and refreshed the digest-pinned
  SDK and ASP.NET runtime container images.
* Updated the pinned .NET SDK 11.0.101 and ASP.NET Core 11.0.1 image digests to
  Microsoft's 2026-12-21 rebuilds. The earlier runtime image contained glibc and
  shadow packages with HIGH vulnerabilities that the rebuild fixes (#748).
* Customizing OpenID Connect events no longer removes the authentication freshness
  check. Application handlers now run alongside it, and options that would bypass
  it while `MaxAgeSeconds` is set are rejected. A redirect handler can add or
  shorten `max_age`, but not remove or increase it (#748).

### Fixed

* Browser `POST`, `PUT`, `PATCH`, and `DELETE` requests without an antiforgery
  token now keep their original `404`, `405`, or `500` status and error page
  instead of returning an empty `400`. Only the error page is exempt from
  antiforgery validation; other actions still require a token (#830).
* The DCO check now has a boundary for `main`, so it keeps working after the
  3.0.0 squash merge (#748).
* The signature-policy negative tests now require the specific unsigned,
  untrusted-signer, or integrity diagnostic. Any installation failure could
  pass before, because the evidence path itself contained a matching word (#746).

### Breaking changes

* Moved the generated application baseline from .NET 10 to .NET 11 STS, SDK
  11.0.101, runtime and aligned ASP.NET Core/EF Core packages 11.0.1, `net11.0`,
  and C# 15. Existing generated applications are not modified; follow the 2.x
  to 3.0 migration guide and retain a tested rollback branch or artifact.
* Non-Development startup now rejects missing, empty or wildcard
  `AllowedHosts` by default and rejects enabled OpenID Connect providers that
  set `SaveTokens=true`. Documented opt-outs retain explicit warnings rather
  than silently weakening the deployment posture (#741).
* SQL Server scaffolds explicitly retain database compatibility level 150 and
  omit the SQLite migration history. Consumers must generate and review
  provider-specific migrations instead of applying the SQLite history (#742).

### Added

* Added an upgrade guide for existing generated applications, with a worked
  cookie/SQLite example, stop conditions, and rollback instructions (#807).
* Added a guide to optional template baselines, covering a two-directory
  comparison, a protected baseline branch with version tags, sample GitHub
  rulesets, and separate baseline and integration reviews (#808).
* Added `eng/Compare-TemplateVersions.ps1`, a read-only maintainer script that
  generates an application from two template versions and reports file,
  dependency, and configuration changes, with an optional Git patch (#809).
* Added `eng/Test-TemplateUpgrade.ps1` and a CI job that upgrade a customized
  cookie/SQLite application from the pinned 2.11.17 package to the local
  candidate and report versions, conflicts, and cross-major steps (#810).
* Added ADR-0007, which evaluates recording template generation inputs
  and recommends an external maintenance record over a new template option (#811).
* Added a guide to reconciling central package versions and lock files during a
  template upgrade, and extended `eng/Test-TemplateUpgrade.ps1` to check internal
  version ranges and detect stale lock files (#812).
* The publish workflow now installs the exact release package in a clean
  environment and tests all six scaffold combinations before anything is
  published. It previously checked only the package served afterward. Both checks
  run in separate jobs without publication permissions (#746).
* Added `scripts/Validate-PublishedSite.ps1`, which checks the built
  documentation site for unlinked pages, broken published URLs, blocked assets,
  unescaped markup, and unsafe URL schemes, with a table of what each
  documentation check covers. Linked eight pages it found unreachable (#813).
  Pull requests that change only `src/` now run the documentation checks too,
  so a broken API comment is found before merge.
* Added a tutorial that makes one read-only page public in a secured
  application, with sample code in `examples/public-notices` and access tests.
  `eng/Test-PublicFeatureExample.ps1` runs them in CI and checks that the example
  is not in the template package or a default scaffold (#814).
* Added a technical evaluation guide for external reviewers, with steps to
  reproduce the version comparison and access tests, a claim-to-evidence table,
  and a findings template (#815).

### Changed

* Aligned the remaining release-assurance jobs on the reviewed Harden-Runner
  2.24.0 pin and extended CI, DCO, documentation, version-consistency, and SQL
  Server provider validation to pull requests targeting `release/3.0.0`.
* Kept candidate changelog and release-note language explicitly unpublished,
  made tag-aware validation reject unfinished release markers, and synchronized
  the published-package verification baseline with release 2.11.13.
* Internationalized template-owned browser text with validated request-culture
  configuration, neutral resources, culture-aware document metadata, and
  documented localization extension points.
* Strengthened the generated browser accessibility baseline with skip
  navigation, visible keyboard focus, forced-colors behavior, right-to-left
  document direction, and integration-test coverage.
* Added native ASP.NET Core OpenAPI generation with configuration-driven
  exposure: enabled in Development and disabled by default outside Development.
  API version negotiation and Sunset behavior remain unchanged, and no
  interactive Swagger UI dependency is introduced (#779).
* Hardened external authentication with OIDC freshness validation, retained
  `SaveTokens=false`, exact ordinal external-login identity keys, and tested
  OAuth, OIDC, SAML and antiforgery boundaries (#740).
* Defined terminal and transient audit-worker failure behavior, durable outbox
  replay and reconciliation recovery, and preserved the audit-completion v1
  contract across SQLite and SQL Server compatibility validation (#742, #743).
* Redacted exported HTTP telemetry path data, prevented duplicate runtime
  instrumentation, and validated representative real-Kestrel protocol,
  forwarded-header, compression and error-handling behavior (#745).
* Validated the digest-pinned .NET 11 SDK/runtime containers on native Linux
  x64 and ARM64, preserved non-root execution and explicit mounts, and
  documented the x86-64-v2 and production preflight requirements (#747).

### Added

* Added a public December 2026 through December 2027 roadmap, an accessibility
  policy and validation checklist, and a prospective Developer Certificate of
  Origin policy with automated commit-trailer validation.
* Added a clean .NET 11 template-package consumer gate that installs one exact
  candidate from an isolated feed and validates all six authentication/database
  combinations through manifest checks, locked restore, Release build, and the
  configured Microsoft.Testing.Platform `.slnx` test command. The protected
  publish workflow separately downloads, verifies, and repeats the matrix for
  the repository-signed package NuGet.org serves after publication (#746).

### Security

* Added positive and negative template signature-policy tests for a valid
  NuGet.org repository signature, unsigned local-feed behavior under `accept`
  and `require`, a tampered signed package, and an untrusted signer policy.
  The mandatory pre-3.0.0 NuGet author-signing review first renewed the
  deferral (#746); ADR-0006 then superseded it, so native author signing is
  not required for 3.0.0 under the organization release-signing policy (#780).

### Documentation

* Documented local/private feed trust configuration, the distinct NuGet
  repository-signing, author-signing, Sigstore, provenance, SBOM and hash
  boundaries, the post-publication incident path, and the actual
  Microsoft.Testing.Platform `--solution <name>.slnx` onboarding command (#746).

The following work established the preview baseline on 2026-12-02.

### Changed

* Established the reversible `release/3.0.0` baseline on .NET SDK 11.0.100,
  `net11.0`, C# 15, .NET 11 framework-coupled packages, and digest-pinned .NET
  11 SDK and ASP.NET Core container images.
* Kept dependency versions in `Directory.Packages.props` and shared build,
  language, framework, version, restore, analyzer, and Source Link parameters in
  root `Directory.Build.props`; project files inherit those values.
* Updated Dependabot grouping and major-version boundaries for the .NET 11
  validation line while leaving unrelated package versions unchanged.

### Compatibility

* At the preview stage, this was an unreleased validation baseline rather than
  an approved stable release. The 2.x/.NET 10 line remains independently
  serviceable on `main`. Existing generated applications are unchanged, and
  rollback consists of returning to the latest published 2.x package.

## 2.11.19 - 2026-12-25

### Security

* Pinned Azure Linux 3.0 runtime packages `icu` to `72.1.0.3-3.azl3` and `krb5` to `1.21.3-9.azl3`
  to address the five HIGH findings that blocked 2.11.18 publication. The container scan threshold is unchanged.

## 2.11.18 - 2026-12-25

### Changed

* Refreshed the Docker build stage's pinned .NET SDK 10.0.405 image digest from `75e4e16` to `20ea3ff`.
  The final ASP.NET runtime image and the Azure Linux package fixes introduced in 2.11.17 remain unchanged.

## 2.11.17 - 2026-12-19

### Security

* Applied exact Azure Linux 3.0 security package builds for `expat`, `pcre2`, and `zstd-libs` in the final runtime
  image, remediating the nine HIGH findings that correctly stopped 2.11.16 publication. The base image remains pinned
  by immutable digest, both x64 and ARM64 repositories provide the fixed builds, package caches are removed in the
  same layer, and the fail-closed HIGH/CRITICAL release threshold remains unchanged.

## 2.11.16 - 2026-12-19

### Changed

* Reworked the ZAP DAST job summary to lead with the overall gate verdict, keep scope and scanner checks separate,
  report detected, suppressed, and unsuppressed instance counts at every severity, and explain applied, unused, and
  expired suppressions without copying sensitive request or response data.
* Constrained the reviewed login `ReturnUrl` suppression by parameter, Low confidence, empty evidence, and an explicit
  review date so changed or stronger scanner evidence remains unsuppressed.
* Refreshed the pinned .NET 10.0.405 SDK container image digest while retaining the .NET 10 feature band and
  `net10.0` target.
* Updated pinned GitHub Actions, including Harden-Runner 2.24.1, CodeQL 4.39.7, the GitHub App token action 3.5.0,
  and the release pull-request action 8.1.4.

### Fixed

* Granted both stable-release container calls the reusable workflow's validated permission superset while retaining
  each called job's narrower runtime token, preventing release-tag runs from failing during workflow startup.

## 2.11.15 - 2026-12-12

### Changed

* Moved the final ASP.NET Core 10.0.16 runtime stage from Ubuntu 24.04 to Microsoft's Azure Linux 3.0 image while
  retaining the .NET 10 target, Microsoft runtime family, built-in non-root user, and port 8080 contract.
* Reordered stable publication so the exact exported container candidate passes the fail-closed Trivy HIGH/CRITICAL
  gate before the NuGet publication job can start. Container publication later consumes that retained archive rather
  than rebuilding it, and the package environment no longer pauses for reviewer approval.
* Reserved the macOS template smoke test for release tags instead of every pull request. The publication workflow now
  waits for that release-only check, while the protected `main` baseline retains the other 12 required checks.
* Restricted manual template-package workflow runs to pack-and-validate only. NuGet publication is now reachable only
  from the provenance-gated stable tag workflow.

### Security

* Removed the `libc6` and `libc-bin` findings for CVE-2026-136270 that blocked the 2.11.14 signed-container release.
  Trivy 0.70.0 with a fresh vulnerability database reported no HIGH or CRITICAL findings in the replacement Microsoft
  Azure Linux 3.0 ASP.NET runtime image during release preparation.
* Prevented a container vulnerability failure from leaving another partially published release: failed container
  preflight now blocks GitHub package evidence attachment and NuGet publication.
* Enforced release-tag provenance before automated publication: the tag must resolve to the current protected `main`
  tip produced by a merged pull request, and every baseline check plus the release-only macOS smoke test must pass.

## 2.11.14 - 2026-12-12

### Changed

* Updated the .NET 10 Microsoft dependencies to 10.0.16, including a central pin for
  `Microsoft.Bcl.Cryptography` 10.0.16, and refreshed all affected lock files (#792).
* Updated the pinned .NET SDK container image from 10.0.404 to 10.0.405 and refreshed the pinned ASP.NET Core 10.0
  runtime image digest while retaining the .NET 10 tags and `net10.0` target (#793).
* Updated the pinned CodeQL action from 4.39.5 to 4.39.6 (#794).

### Security

* Remediated the high-severity `Microsoft.Bcl.Cryptography` transitive dependency vulnerability
  [GHSA-jhxf-6qff-p2jg](https://github.com/advisories/GHSA-jhxf-6qff-p2jg) without suppressions or weakened audit
  enforcement (#792).
* Added a strictly bounded OWASP ZAP active-scan phase for the disposable package-generated loopback application. The
  scan uses Low attack strength, a two-minute overall bound, a one-minute per-rule bound, and the existing scope guard,
  alert gate, report publication, and unconditional cleanup required by issue #767. Active rule 10106 is disabled
  because its HTTPS-variant probe leaves the exact authorized HTTP origin; the strict scope guard remains unchanged.
  A single exact rule-and-URL suppression records ZAP path-traversal rule 6's Low-confidence false positive for the
  login action's locally validated `ReturnUrl`, including its rationale, owner, and review condition.
* Changed CI Harden-Runner enforcement from audit to block by default after
  three successful cross-platform block-mode soak runs on `main`, including a
  run after Dependabot updated Harden-Runner to 2.24.0. The checked-in endpoint
  lists remain narrowly scoped and folded as space-separated YAML scalars; no
  endpoint was added. Manual dispatch retains an explicit audit override for
  diagnosing a newly blocked dependency before a justified endpoint is added
  and the complete workflow is rerun in block mode (#771).

## 2.11.13 - 2026-12-05

### Added

* Added a `Build repeatability` CI job for the OpenSSF Best Practices `build_repeatable` criterion. It makes two
  independent clean builds of the commit, each from a fresh clone and an empty NuGet cache in locked mode. It fails
  unless every project-owned assembly is bit-for-bit identical, the template package entries match after normalizing
  NuGet's random packaging values, and both builds used the same SDK version and lock files. It publishes a JSON and
  Markdown verification report, and tagged releases now require the check before publishing. Raw `.nupkg` bytes are
  reported but not gated, and the expected differences, including the build-path dependency of the Razor and xunit.v3
  generated sources, are documented in Build Quality and Reproducibility (#777).

### Changed

* Updated `Sustainsys.Saml2.AspNetCore2` from 2.11.1 to 2.11.2 and refreshed the affected lock files (#783).
* Refreshed the pinned .NET 10 SDK and ASP.NET Core runtime container image digests while retaining the .NET 10 image
  tags and `net10.0` target (#784).
* Updated Harden-Runner from 2.23.0 to 2.24.0 while retaining immutable commit-SHA pinning (#785).
* Deferred Serilog 11 updates because they require Microsoft.Extensions 11 and the coordinated .NET 11 migration;
  the current template remains on the .NET 10-aligned Serilog packages (#786).
* Adopted the organization release artifact signing and supply-chain trust policy (AsiBackbone/.github#83) in
  [ADR-0006](docs/adr/0006-adopt-organization-release-signing-policy.md), which supersedes ADR-0005. NuGet author
  signing is no longer deferred: it is not required, and ADR-0006 records the owner, rationale, residual risks and
  reconsideration triggers, and discharges ADR-0005's mandatory review, including the review renewed for 3.0.0.
  ADR-0005 is kept as history. The release checklist replaces the deferral-date check with a reconsideration-trigger
  check and relies on the release workflow's post-publication `dotnet nuget verify --all` of the package NuGet.org
  serves (#746). The security policy, README, maintainer guide and
  release articles describe the NuGet.org repository signature, the GitHub Release package's Sigstore bundle, the
  OCI digest signature, provenance and Trusted Publishing as separate controls. New release evidence records the
  adopted decision and the separate repository-signature verification; `scripts/Test-ReleaseEvidence.ps1` checks
  both. Existing release gates, including #746 and #748, are unchanged, and published evidence and release notes are
  not rewritten (#780).

### Security

* Completed the .NET 11 CSRF and external-authentication assurance pass with
  successful OAuth and OIDC authorization-code transactions, OIDC pushed
  authorization, and a signed, state-bound cross-site SAML assertion consumer
  service flow. Corrected the SAML `ModulePath` default from the complete ACS
  path to the `/Saml2` handler prefix, which correctly produces `/Saml2/Acs`;
  MVC antiforgery protection remains global and no broad callback exemption was
  introduced (#740).
* External login persistence now uses exact ordinal equality for the provider
  name and provider user ID pair. A length-prefixed binary identity key makes
  uniqueness independent of SQLite and SQL Server text collations, while the
  existing normalized provider name remains administrative lookup data only.
  The migration backfills existing links from their authoritative stored pair,
  and scheme selection remains a separate allowlisted operation (#740).
* The documentation landing-page validator now requires the Content Security Policy element inside `<head>`
  (browsers ignore one elsewhere), classifies a script's `src` only after removing control characters and spaces as
  URL parsing does (so `&#x1f;https://...` is no longer treated as relative), and finds the DocFX theme script
  among real `<script>` elements rather than by raw text, so a copy in a comment or `<textarea>` does not count.
  External script sources are compared by parsed origin, so same-origin forms such as
  `https://asibackbone.github.io?x=1` or an explicit `:443` pass while userinfo or lookalike hosts fail.
  `javascript:` values are now checked only in attributes that hold a URL (for example `href`, `src`,
  `formaction`, `data`, `poster` or `xlink:href`), so text such as `data-example="javascript:..."` no longer fails.
  Content inside `<template>`, `<svg>` or `<math>` no longer counts toward the head, the policy or the theme script,
  and script URLs are normalized exactly as the URL parser does (a space inside the host stays invalid).
  The fixes came from review of AsiBackbone/ReferenceApplication#202 and follow up #773.
* The documentation landing-page validator now compares `<script>` types by MIME essence (the part before any `;`,
  trimmed, ignoring case), so `type="text/javascript; charset=utf-8"` and `language="javascript "` are hash-checked
  instead of skipped as data blocks. This is deliberately stricter than the HTML standard's whole-string match. A
  self-test now also covers inline speculation rules. Content of text elements such as `<textarea>`, `<title>` and
  `<style>` is read as text, so a `<!--` inside one can no longer hide later scripts, event handlers or a second
  policy element. The policy checks match the Framework's validator again
  (AsiBackbone/AsiBackbone#992; follow-up to #773).
* The documentation site now declares the organization's shared `<meta>` Content Security Policy (landing-page
  standard 3.3.0) immediately after `<meta charset>` in the DocFX layout override. `Validate-LandingPage.ps1` requires
  the exact policy in the override and on every built page except generator reports and DocFX `toc.html` fragments.
  It also fails when an executable inline script, including the rendered DocFX theme bootstrap, is not covered by the
  policy's hash, when an external script is not same-origin, when a page uses inline event handlers or `javascript:`
  URLs, or when `_googleAnalyticsTagId` is set. The checks are the same as the Framework's (#773).
* Documented that the OWASP ZAP gate is a required control. It runs inside the required
  `Template smoke test (ubuntu-latest)` check, so a scope-guard, canary, time-bound, or alert-gate failure blocks
  merging to `main`. The DAST article, the repository security profile, and the `eng/repository-controls` README now
  say so, and correct the earlier statement that the scan was not yet a required check. The ruleset baseline is
  unchanged because no check context changed (#767).
* The OWASP ZAP scan of the package-generated application now fails CI on any Medium or High alert that is not covered
  by a reviewed suppression. Low and Informational alerts stay report-only. Suppressions live in
  `.zap/alert-suppressions.json`. Each one names one rule and one anchored URL pattern, with a rationale, owner and
  review condition, and the file currently holds none. A controlled insecure-headers fixture proved the gate fails, and
  cleanup was confirmed after timed-out and cancelled scans (#767).
* Added a report-only OWASP ZAP scan to the Linux template smoke test. It spiders and passively analyzes the
  loopback-only application scaffolded from the template package built in the same run, publishes JSON and HTML
  reports with a job summary, and never fails on alerts. The job fails only when ZAP requests a URL outside the
  authorized origin, when a passive-scan canary shows the scanner analyzed nothing, or when the scan errors or exceeds
  its time bound. The ZAP stable image is pinned by digest, and the scan, triage process, local reproduction, and limits
  are documented (#767).
* Added `aka.ms` to the smoke-test runner egress allow-list. Harden-Runner now enforces block mode on Windows, where
  the .NET SDK installer downloads through that redirect (#767).

## 2.11.12 - 2026-11-27

### Security

* Updated `Sustainsys.Saml2.AspNetCore2` from 2.11.0 to the upstream 2.11.1 security release, which addresses
  insufficient LogoutRequest validation, missing HTML output encoding, incorrect RelayState integrity validation, and
  denial of service caused by missing input validation. Refreshed both license inventories to reference the exact
  2.11.1 package metadata and `v2.11.1` source tag (#760).
* Added three read-only repository assurance agent profiles for security, release, and quality reviews. A new governance
  validator checks their bounded capabilities, maintainer-only placement, documentation, template exclusions, package
  contents, and generated scaffold boundary. The validator includes regression self-tests and now runs in CI (#750,
  #751).
* Updated pinned GitHub Actions, including CodeQL 4.39.5, Cosign Installer 4.1.4, and zizmor 0.9.2, while preserving
  immutable commit-SHA pinning (#763).

### Changed

* Refreshed the package lock files for `Sustainsys.Saml2.AspNetCore2` 2.11.1. Its Microsoft.IdentityModel SAML
  dependencies move from 5.2.4 to 5.7.0 (#760).
* Updated `coverlet.MTP` from 10.1.0 to 10.1.1 and ReportGenerator from 5.6.0 to 5.6.1 (#759, #761).
* Refreshed the pinned .NET 10 SDK and ASP.NET Core runtime container image digests used by newly generated
  applications. The .NET major version, image tags, Dockerfile structure, and intended runtime behavior remain
  unchanged (#762).
* Added repository assurance documentation and formalized the controlled contribution, pull-request approval, and
  AI-assisted organization proposal process. These maintainer-governance files are excluded from the template package
  and generated applications (#738, #752-#757).
* CI restore and build commands now explicitly target `NetCoreApplicationTemplate.slnx`, avoiding ambiguity between
  the solution and the template-packaging project at the repository root (#750).

## 2.11.11 - 2026-11-21

### Security

* Added package source mapping to the repository and generated scaffold so every package ID is explicitly routed to
  NuGet.org. Applications that add a private feed must also map its package IDs; see
  [Package Source Mapping](docs/articles/build-quality.md#package-source-mapping) (#706).
* Refreshed the pinned .NET 10 SDK and ASP.NET Core runtime container image digests used by newly generated
  applications. The .NET major version, image tags, Dockerfile structure, and intended runtime behavior remain
  unchanged.
* Added exact package-, version-, and CVE-scoped dependency-check suppressions for OpenTelemetry scanner matches from
  unrelated Go and JavaScript components. The suppressions do not hide a vulnerability in the referenced .NET
  packages and expire on 2027-02-28 (#735, #736).

### Fixed

* `Directory.Build.props` no longer sets `InformationalVersion` to `$(Version)+$(RepositoryUrl)`. The line was evaluated before `RepositoryUrl` was defined, so repository and generated-application assemblies reported `<version>+.<commit>` (for example as OpenTelemetry `service.version`). They now report the SDK default, `<version>+<commit>`; Source Link still records the repository. Repository tests guard both the property and the built value (#710).

### Changed

* Link validation no longer sends Zenodo archive DOIs through Lychee. Zenodo intermittently times out or returns 
  HTTP 500 to automated requests, which failed DOI links it did not change. A dedicated step 
  resolves every Zenodo DOI in the Markdown with bounded retries: it fails scheduled and manual runs, so an archive 
  that stops resolving is still reported, and only warns on pull request and push runs.
* The documentation homepage names the latest published release with links to its GitHub Release and release notes, and `scripts/Validate-VersionConsistency.ps1` checks the homepage and Template Packaging page against the README Current Release block. `scripts/Test-PublishedReleaseReferences.ps1` checks the same release references in the generated HTML before deployment and on the deployed site after each publication, reporting deployment lag, HTTP failures, missing markers, and version mismatches separately. The documentation currency review records the reviewed pages and decisions (#718).
* `CODE_OF_CONDUCT.md` is now identical to the AsiBackbone organization Code of Conduct (Contributor Covenant 2.1), so every AsiBackbone repository carries the same text and reporting contact. The statement that NetCoreApplicationTemplate also follows the .NET Foundation Code of Conduct moved to `COMMUNITY_STANDARDS.md`.
* Moved `AGENTS.md`, `CODE_OF_CONDUCT.md`, `COMMUNITY_STANDARDS.md`, `GOVERNANCE.md`, `MAINTAINERS.md`, `RELEASE.md`, and `SUPPORT.md` from `.github/` to the repository root, matching AsiBackbone and Learning. Links, the release workflow, version-consistency validation, and the template exclusions were updated; the generated scaffold's file list is unchanged (#707).
* Updated the central transitive `System.Security.Cryptography.Pkcs` pin from 10.0.13 to 10.0.14 and refreshed the
  affected package lock files. Existing generated applications can adopt the same patch independently without
  regenerating from the template.
* Updated the .NET 10 framework-coupled dependencies to their current servicing releases: Entity Framework Core,
  ASP.NET Core authentication and testing, and Microsoft.Extensions configuration packages are now 10.0.15.
  Dependabot ignores future major-version updates for framework-coupled Microsoft packages so the template remains
  on .NET 10.
* Updated OpenTelemetry packages to 1.21.0 and AspNet.Security.OAuth.GitHub to 10.1.0.
* Updated repository tooling and tests: Microsoft.SourceLink.GitHub 10.0.404, Microsoft.NET.Test.Sdk 18.12.0,
  xunit.v3 4.0.3, and ReportGenerator 5.6.0.

## 2.11.10 - 2026-11-14

### Security

* Added Sigstore keyless signing for the exact template package attached to each GitHub Release, with verification before NuGet publication.
* Added digest-bound verification for published container signatures and provenance.

### Fixed

* Corrected successful Sigstore package and container verification paths so rejected negative checks do not leave a failing process exit code.

### Changed

* Updated OpenTelemetry ASP.NET Core and HTTP instrumentation packages to 1.20.2.

## 2.11.9 - 2026-11-10

### Security

* Refreshed the pinned ASP.NET Core 10 runtime image in generated Dockerfiles to pick up the Ubuntu APT fix for
  CVE-2026-109518, which blocked signed container publication for 2.11.8.

### Changed

* Updated the pinned .NET 10 build image to SDK 10.0.404.
* Grouped .NET container dependency updates and restricted automated updates to the supported .NET major version.

## 2.11.8 - 2026-11-06

### Changed

* Related Projects now describes ReferenceApplication as stable `1.x` instead of pre-release, matching its prepared
  `1.0.0` release.
* Added a "Try the Generated App in Five Minutes" path to the README. It scaffolds a disposable app from the published
  template package, names three observable defaults (the authenticated fallback redirect to `/Account/Login`, no
  built-in sign-in provider, and the security headers on that redirect response), explains the live/ready
  health-probe split, and ends with cleanup. "Quick Start from Source" is now labeled for contributors and template maintainers.
* Added ReferenceApplication to Related Projects as the runnable NCAT + AsiBackbone integration specimen, and added a
  "Feedback that helps most now" section with direct Q&A, Ideas, and Architecture & Integration links and concrete
  questions. Issue forms remain the route for concrete work.
* Reviewed repository and NuGet discovery metadata together. The template package adds the `authentication`,
  `authorization`, `ef-core`, `security-headers`, and `structured-logging` tags, starting with the next published
  package; the review is recorded in Template Packaging, and a repository lint test pins the reviewed tag set.
* Replaced the repository icon, documentation logo, favicon, NuGet package icon, and social preview with the
  layered-pages glyph from the AsiBackbone glyph family. File names and image dimensions are unchanged. Removed the
  superseded `docs/images/logo.svg` source and updated `ASSETS-LICENSES.md`.
* Refreshed the pinned .NET 10 SDK and ASP.NET Core runtime container image digests used by newly generated
  applications. The image tags, target framework, Dockerfile structure, and intended runtime behavior remain unchanged.
* Updated ReportGenerator and the pinned GitHub Actions used by repository validation and release automation.
* Hardened release publication so the README current-release block and both support-policy release markers advance
  together after publication, with version-consistency validation rejecting drift between them.

### Security

* Restored the reviewed, package-specific dependency-check suppressions for Source Link and the remaining
  OpenTelemetry .NET packages where the scanner maps vulnerabilities from unrelated ecosystems or components. Each
  suppression remains version-scoped, documented, and validated against the centrally pinned package set.

### Compatibility

* This is a backward-compatible patch release for the feature-complete 2.x line. The package ID, template identities,
  short name, supported options, public application surface, and `net10.0` target remain unchanged.
* Existing generated applications are not modified. Newly generated applications receive refreshed container image
  digests, while the package discovery tags, icon, documentation, and repository automation do not change application
  runtime behavior.

## 2.11.7 - 2026-10-25

### Changed

* Updated `Microsoft.SourceLink.GitHub` from `10.0.402` to `10.0.403`, and refreshed the affected package lock files.
* Updated dependencies from `10.0.13` to `10.0.14`, and refreshed the affected package lock files.
  - Updated `Microsoft.AspNetCore.Authentication.Google`
  - Updated `Microsoft.AspNetCore.Authentication.MicrosoftAccount`
  - Updated `Microsoft.AspNetCore.Authentication.OpenIdConnect`
  - Updated `Microsoft.AspNetCore.Mvc.Testing`
  - Updated `Microsoft.EntityFrameworkCore`
  - Updated `Microsoft.EntityFrameworkCore.Design`
  - Updated `Microsoft.EntityFrameworkCore.Sqlite`
  - Updated `Microsoft.EntityFrameworkCore.SqlServer`
  - Updated `Microsoft.EntityFrameworkCore.STools`
  - Updated `Microsoft.Extensions.Configuration.Abstractions`
  - Updated `Microsoft.Extensions.Options.ConfigurationExtensions`
  - Updated `Microsoft.SourceLink.GitHub`

### Security

* Updated the narrowly scoped OWASP Dependency-Check suppression for CVE-2026-54285 to the currently referenced
  `OpenTelemetry.Exporter.OpenTelemetryProtocol` 1.20.1 NuGet package. The CVE affects the JavaScript
  `@opentelemetry/core` package rather than OpenTelemetry .NET; other package versions and vulnerabilities remain
  scanned.
* Pruned obsolete OpenTelemetry and Source Link suppressions and strengthened suppression validation so an exact NuGet
  package/version suppression must match the version currently pinned in `Directory.Packages.props`. Future package
  updates now require an explicit suppression review instead of silently leaving stale entries behind.

### Fixed

* Updated scaffold smoke and option-matrix test commands to pass the generated `.slnx` through the explicit
  `dotnet test --solution` option required by the .NET 10 Microsoft Testing Platform command line.
* Updated the support policy's published-release marker from 2.11.5 to 2.11.6 while 2.11.7 is being prepared.

### Compatibility

* This is a backward-compatible patch release for the feature-complete 2.x line. The package ID, template identities,
  short name, supported options, public application surface, generated behavior, and `net10.0` target remain unchanged.
* Existing generated applications are not modified. The `--solution` correction affects repository validation only,
  and consumers may service the listed package versions independently.

## 2.11.6 - 2026-10-24

### Added

* Added a versioned desired-state manifest for NCAT's GitHub-hosted repository controls in `eng/repository-controls`,
  covering the `main` ruleset, required status checks, merge methods, force-push and deletion protection, code-scanning
  thresholds, secret scanning and push protection, merged-branch cleanup, and the `template-package-publish` reviewer
  requirement.
* Added `scripts/Test-RepositorySecurityControls.ps1`, a read-only drift audit that compares the live repository with
  that manifest and exits nonzero on material drift. Controls the current token cannot read are reported as
  unavailable rather than compliant, and `-FailOnUnavailable` makes them blocking for release readiness. The script has
  no apply mode, and its self-test, which runs in CI, verifies that it sends only GET requests.
* Added the weekly and on-demand `Repository Controls Audit` workflow, which runs the audit with the read-only job
  token, writes the result table to the job summary, and uploads it as drift evidence. Template packages and generated
  applications are unaffected.
* Added a machine-readable source of truth for the six supported `authProvider` and `dbProvider` combinations. CI now
  generates its option matrix from that contract, validates it against the template choices and published
  documentation, and continues to build and test every supported combination. No template option was added or removed.

### Changed

* Updated FsCheck from 3.4.0 to 3.6.0 and all four OpenTelemetry packages from 1.20.0 to 1.20.1, then refreshed the
  Web and test-project lock files. The package identities and generated application configuration remain unchanged.
* Refreshed the pinned .NET SDK 10.0.402 and ASP.NET Core 10.0 container image digests used by generated applications.
  The image tags, target framework, and generated Dockerfile structure remain unchanged.
* Updated pinned GitHub Actions used by repository and release automation, including CodeQL 4.39.1, Harden-Runner
  2.22.2, Docker Login Action 4.7.0, and Zizmor Action 0.8.0. Generated applications are unaffected.
* Reordered the documentation landing-page project cards to follow the organization path from Learning through the
  framework and template to the ReferenceApplication, without changing their text or destinations.

### Fixed

* Made first-contact descriptions consistently present NCAT as a reusable, production-oriented ASP.NET Core baseline.
  The documentation homepage title, hero, search description, and site metadata no longer lead with "secure-by-default
  starting point", and the root README, NuGet package README and description, Zenodo description, and citation
  abstract use the same wording. Each now states nearby that NCAT is not a finished, penetration-tested, or certified
  application and that generated applications still need application-specific configuration, threat analysis,
  deployment controls, testing, and security review. Template behavior and generated output are unchanged.
* Corrected the Repository Security Profile's required-check baseline to the 12 checks the `main` ruleset enforces, and
  explained why path-filtered checks cannot be required. Corrected the security, release, and container publishing
  documentation that still described a separate `container-publish` approval: container publication runs only after
  the approved `template-package-publish` job.
* Aligned the Repository Security Profile, GitHub workflow guide, contributing guide, maintainer, governance, and
  CODEOWNERS documentation with the live `main` ruleset, which has no bypass actors. They no longer describe a retained
  administrator bypass, the repository-controls manifest documents its empty `bypass_actors` list as deliberate, and
  the emergency-bypass procedure is replaced by a recovery and escalation path built on temporary, audited ruleset
  changes.

* Aligned the Development Serilog rolling-file sink with the documented generated-application default,
  `Logs/application-web-.log`. Freshly scaffolded applications now use the same file name in Development as the base
  settings, and the Development configuration example matches the generated settings.
* Stopped generated applications from logging a spurious fatal "application terminated unexpectedly" error with a
  `HostAbortedException` stack trace whenever an EF Core design-time command such as `dotnet ef migrations add`,
  `dotnet ef migrations list`, or `dotnet ef database update` runs. The bootstrap `catch` in `Program.cs` now excludes
  `HostAbortedException`, which those commands throw on purpose to stop the host after it is built. Genuine startup
  failures are still logged as fatal and rethrown.
* Prevented `/health/audit-integrity` from reporting `Healthy` when no `audit`-tagged health check is registered. The
  unconfigured endpoint now returns HTTP 503 with `NotConfigured`; configured audit checks retain their existing
  Healthy, Degraded, and Unhealthy behavior.
* Updated the support policy's published-release marker from 2.11.4 to 2.11.5 while 2.11.6 is being prepared.

### Compatibility

* Existing generated applications are not modified. Consumers can apply the same one-line filter,
  `catch (Exception ex) when (ex is not HostAbortedException)`, to their own `Program.cs`.
* This is a backward-compatible patch release for the feature-complete 2.x line. The package ID, template identities,
  short name, supported options, public application surface, and `net10.0` target remain unchanged.
* Existing applications can independently adopt the corrected Development log path and audit-integrity endpoint
  behavior. Installing the template package does not update an application that was already generated.

## 2.11.5 - 2026-10-17

### Changed

* Updated the repository test stack to xUnit.net 4.0.2 and xunit.runner.visualstudio 4.0.1, including the locked
  dependency graph, without changing generated application dependencies.
* Updated pinned GitHub Actions used by repository automation, including CodeQL 4.39.0.
* Added the ReferenceApplication integration walkthrough to the documentation ownership contract, site navigation,
  and Related projects section. Generated applications are unaffected.
* Updated 17 centrally managed dependencies and refreshed the Infrastructure, Web, and test-project lock files:
  .NET, ASP.NET Core, and EF Core servicing packages move from 10.0.12 to 10.0.13;
  Microsoft.NET.Test.Sdk moves from 18.10.1 to 18.11.0; Microsoft.SourceLink.GitHub moves from 10.0.401 to
  10.0.402; and the four OpenTelemetry packages move to 1.20.0.

### Fixed

* Scoped EF Core migration files under `Data/Migrations` as generated code and suppressed `IDE0005`, `IDE0161`,
  and `CA1861` for those files so valid `dotnet ef migrations add` output no longer fails warnings-as-errors builds.
  Strict analyzer enforcement remains unchanged for application source code.
* Updated the support policy's published-release marker from 2.11.3 to 2.11.4 while 2.11.5 is being prepared.

### Compatibility

* This is a backward-compatible patch release for the feature-complete 2.x line.
* Existing generated applications are not modified. Consumers can copy the scoped migration analyzer configuration
  into an existing application if generated EF Core migrations fail its warnings-as-errors build.
* The package ID, template identities, short name, supported options, public application surface, and `net10.0`
  target remain unchanged. Projects generated from 2.11.5 receive the dependency servicing described above.

## 2.11.4 - 2026-10-15

### Security

* Refreshed the pinned ASP.NET Core 10.0 runtime image digest included in generated projects to the image that
  carries the 10.0.13 .NET and ASP.NET Core runtimes. The digest pinned by 2.11.3 still carried the 10.0.12 runtimes,
  which the release container scan reported with fixed high and critical vulnerabilities: CVE-2026-70188 and
  CVE-2026-88092 (critical) and CVE-2026-70175, CVE-2026-70181, CVE-2026-70183, CVE-2026-70186, and CVE-2026-96236
  (high) in the ASP.NET Core runtime, and CVE-2026-58280, CVE-2026-69651, CVE-2026-96225, CVE-2026-96231, and
  CVE-2026-96233 (high) in the .NET runtime. Every finding is fixed in 10.0.13.

### Changed

* Moved the generated projects' Docker build stage from the pinned .NET SDK 10.0.401 image to the pinned .NET SDK
  10.0.402 image, the current 10.0.4xx feature-band image.

### Fixed

* The support policy now identifies 2.11.3, rather than 2.11.2, as the latest published release while 2.11.4 is being
  prepared.

### Compatibility

* This is a backward-compatible patch release limited to container image servicing.
* 2.11.3 was published to NuGet, but its stable release stopped at the container vulnerability gate, so no signed
  2.11.3 container image or container release evidence was published. 2.11.4 supersedes it.
* Applications generated from 2.11.3 or earlier are not modified. They keep their previously pinned image digests
  until their maintainers update the `FROM` lines; the 2.11.4 release notes give the new digests.
* The package ID, template identities, short name, supported options, public application surface, and `net10.0`
  target remain unchanged.

## 2.11.3 - 2026-10-15

### Added

* Added repository-only branch-coverage tests for the classes whose branch coverage was below 80% in the published
  coverage report, covering constructor guards, disabled-mode early returns, synchronous outbox staging, publish
  result dispositions, reconciliation delivery and record-shape findings, remediation input limits, audited
  transaction savepoint and isolation paths, error-page status resolution, and request classification. The new
  test files are excluded from generated scaffolds alongside the existing coverage-only tests.

### Changed

* Aligned the documentation homepage with the organization
  [landing-page standard](https://github.com/AsiBackbone/.github/blob/main/LANDING-PAGE-STANDARD.md) v1.0.0. A hero
  states what the template provides, why it exists, and when to use it; six Start here cards cover generation, first
  run, authentication, logging, data access, and deployment; an Is the template a fit? section adds bounded "When this
  may be unnecessary" guidance pointing to the built-in `dotnet new` templates and selective pattern adoption; and
  Related projects and Design philosophy close the page, stating that neither Learning nor AsiBackbone is a template
  dependency. At a Glance facts and every existing reference section are unchanged. The navbar AsiBackbone menu exposes
  Organization, Learning, Community, Framework, Template, and GitHub, replacing Resources and the redundant Overview
  item; the footer adds source, community, license, and archive links; every page now has a skip link; and the long
  product name in the navbar wraps on small screens instead of causing horizontal scrolling.
  `scripts/Validate-LandingPage.ps1` checks the homepage, navigation, and footer in link validation and documentation
  publishing (AsiBackbone/.github#18). Generated applications are unaffected.
* Normalized the documentation homepage section headings to sentence case (for example, At a glance, Deployment &
  operations, and Learn the architecture), matching the required sections and the sibling sites; heading anchors are
  unchanged. The Learning and AsiBackbone related-project cards now use the descriptions those projects publish on
  their own homepages, and the link to Audit Accountability Integration moves into the statement that neither related
  project is a template dependency. `scripts/Validate-LandingPage.ps1` now rejects title-case homepage headings and
  rewritten related-project descriptions (#627). Generated applications are unaffected.
* The DocFX builds in link validation and documentation publishing now run with `--warningsAsErrors`, so a DocFX
  warning fails the workflow instead of publishing a site with warnings. The new
  `scripts/Validate-DocFxStrictBuild.ps1` runs in CI build validation and fails if any workflow DocFX build drops the
  flag or if either workflow stops building DocFX, and the README, getting-started article, and pull-request template
  use the same strict command (AsiBackbone/.github#20). Generated applications are unaffected.

* Routed template support questions to the
  [AsiBackbone organization Discussions](https://github.com/orgs/AsiBackbone/discussions) in the README, the packaged
  `PACKAGE-README.md`, the support policy, and the issue-form contact links, and asked project-specific posts to name
  `AsiBackbone/NetCoreApplicationTemplate` and the affected template version. Reproducible defects and vulnerability
  reports keep their existing Issues and private-reporting paths.
* Simplified `PersistenceTimestamp.NormalizeUtc` from a `switch` over `DateTimeKind` to a single conditional, removing
  an unreachable branch that held its security-critical branch coverage below the threshold. `Local` values are still
  converted to UTC and `Utc` and `Unspecified` values are still marked as UTC, so generated applications see no
  behavior change.
* Added the top-level `doi` field for the Zenodo concept DOI to `CITATION.cff`, alongside the existing DOI identifier,
  so citation tools that read only the top-level field resolve the archive.
* Added a GitHub Pages documentation badge to the README, published `docs/public/**` resources with the DocFX site, and
  added navbar logo spacing to the documentation stylesheet. Generated applications are unaffected.

### Fixed

* Resolved the four DocFX link warnings in a clean documentation build. The homepage links to `adr/index.md` and
  `api/index.md` instead of bare directories, and the homepage and navbar Test Coverage links use the published
  coverage URL, because the coverage report is copied into the site only after DocFX runs. The offline link check maps
  that URL to its local placeholder, so the link is still validated on pull requests. The DocFX build now completes
  with no warnings.
* Limited DocFX API metadata generation to the production projects under `src/`. The published API reference no longer
  lists the `ProjectTemplate.Web.Tests` and `ProjectTemplate.Web.Tests.TestControllers` namespaces, and ignored
  release scaffolds under `artifacts/` can no longer add namespaces or about a thousand duplicate-member warnings to
  local documentation builds. `scripts/Validate-ApiReference.ps1` (with `-SelfTest`) now fails link validation and
  documentation publishing when the API reference contains a namespace that is not declared in `src/` or is missing
  one that is. Generated applications are unaffected.
* Fixed the published-HTML metadata script inserting a literal `\n` instead of a line break before `</head>` when the document's line endings differ from the platform's (LF DocFX output processed on Windows). Browsers treated that text as body content, so the injected description meta tags moved into `<body>` and `\n` appeared at the top of the page. The script now matches the document's own line endings, and its self-test covers LF and CRLF documents and rejects any literal `\n`.
* Ensured every published documentation page has page-specific search and social-preview descriptions when authored metadata is absent, and marked generated coverage reports `noindex` so search engines focus on durable documentation.
* The support policy now identifies 2.11.2, rather than 2.11.1, as the latest published release while 2.11.3 is being
  prepared.

### Security

* Pinned the transitive `System.Security.Cryptography.Pkcs` dependency, which `Microsoft.Data.SqlClient` resolved to
  9.0.11, to the patched 10.0.13 release for the .NET denial-of-service advisories CVE-2026-70162
  ([GHSA-2fmv-rv2c-59x7](https://github.com/advisories/GHSA-2fmv-rv2c-59x7)) and CVE-2026-84008
  ([GHSA-846f-f764-76mx](https://github.com/advisories/GHSA-846f-f764-76mx)). The pin is in the packaged
  `Directory.Packages.props`, so generated applications restore the patched version and no longer fail NuGet audit.

### Compatibility

* This is a backward-compatible patch release focused on security servicing, with repository-only test,
  documentation, and citation maintenance.
* Applications generated from 2.11.2 or earlier are not modified. Because NuGet audit warnings are errors in generated
  projects, those applications fail to build with NU1902 or NU1903 until they pin
  `System.Security.Cryptography.Pkcs` to 10.0.13 or later and refresh their lock files; the 2.11.3 release notes
  describe the change.
* The package ID, template identities, short name, supported options, public application surface, container image
  digests, and `net10.0` target remain unchanged.

## 2.11.2 - 2026-10-10

### Changed

* Refreshed the pinned .NET SDK 10.0.401 and ASP.NET Core 10.0 container image
  digests included in generated projects.
* Updated pinned GitHub Actions used by repository CI, security scanning,
  artifact handling, and release workflows.

### Fixed

* The support policy now identifies 2.11.1, rather than 2.11.0, as the latest
  published release while 2.11.2 is being prepared.

### Compatibility

* This is a backward-compatible patch release focused on dependency servicing
  and repository automation maintenance.
* The package ID, template identities, short name, supported options, public
  application surface, and `net10.0` target remain unchanged.

## 2.11.1 - 2026-10-03

### Added

* The published documentation site now includes an XML sitemap at
  `https://asibackbone.github.io/NetCoreApplicationTemplate/sitemap.xml`,
  generated by DocFX on every build.

### Fixed

* `SECURITY.md` no longer references a version-controlled ruleset
  (`eng/repository-controls/main-branch-ruleset.json`) or an audit script
  (`scripts/Manage-RepositorySecurityControls.ps1`) that do not exist in this
  repository. The repository-host controls section now matches the
  branch-protection model in the Repository Security Profile and states that
  those settings are verified manually against its checklist. Two unresolved
  drafting comments were removed.
* `ApplicationSaveChangesInterceptor` documents its four EF Core overrides
  directly instead of inheriting EF Core's comments, which removes four
  `InvalidCref` warnings from the documentation build.
* Relative links in the governance documents now resolve. The files under
  `.github/` linked to root files such as `CONTRIBUTING.md` and `SECURITY.md`
  and to `docs/` as if they lived at the repository root, and `SECURITY.md`
  linked to `SUPPORT.md`, `MAINTAINERS.md`, `GOVERNANCE.md`,
  `COMMUNITY_STANDARDS.md`, and `RELEASE.md` at the root instead of under
  `.github/`. Twenty links returned 404 on GitHub.
* Link validation now also checks `SECURITY.md`, `PACKAGE-README.md`, and the
  Markdown files under `.github/`, so broken links there fail CI.
* `template.json` references the template schema over HTTPS.
* Project branch-status automation no longer fails issue-branch pushes when the
  issue is not yet in the project. The project App token is limited to
  organization Projects, so it cannot add items to a project owned by a
  personal account; the workflow now reports that `Resource not accessible by
  integration` error as a `Project status not updated` warning instead. Any
  other failure to add the issue still fails the job. Project PR-status
  automation reports the same warning when a
  linked issue is not in the project, rather than skipping it silently.
* `ASSETS-LICENSES.md` (repository and generated template) lists the pinned
  versions of `Microsoft.AspNetCore.Mvc.Testing` (10.0.12) and
  `Microsoft.NET.Test.Sdk` (18.10.1); both had fallen behind
  `Directory.Packages.props`.

### Changed

* The Docker Compose file publishes port `8080` on the loopback interface only
  (`127.0.0.1:8080:8080`), and the `docker run` examples do the same. The
  Compose configuration trusts any proxy for forwarded headers during local
  development, so publishing on all interfaces let other machines on the
  network spoof client addresses. To reach the container from another machine,
  change the mapping deliberately and configure explicit known proxies.
* Pinned workflow jobs to `ubuntu-24.04` instead of `ubuntu-latest`, which
  GitHub migrates to Ubuntu 26 beginning October 19, 2026. The template smoke
  test matrix keeps `ubuntu-latest`, `windows-latest`, and `macos-latest`: it
  deliberately tracks current runner images, and its check names are required
  by the `main` ruleset.
* Updated `OpenTelemetry.Extensions.Hosting` and
  `OpenTelemetry.Exporter.OpenTelemetryProtocol` to 1.19.1,
  `OpenTelemetry.Instrumentation.Http` to 1.19.0 (aligning it with the other
  OpenTelemetry instrumentation), `System.Drawing.Common` to 10.0.12,
  `SQLitePCLRaw.bundle_e_sqlite3` to 3.0.5, `Microsoft.SourceLink.GitHub` to
  10.0.401, `FsCheck` to 3.4.0, and `coverlet.MTP` to 10.1.0.
* Moved the version-pinned OWASP Dependency-Check suppressions for
  CVE-2026-54285 to the updated `OpenTelemetry.Extensions.Hosting` 1.19.1,
  `OpenTelemetry.Exporter.OpenTelemetryProtocol` 1.19.1, and
  `OpenTelemetry.Instrumentation.Http` 1.19.0 packages. The CVE affects the
  JavaScript `@opentelemetry/core` package, not these .NET packages. Likewise
  moved the CVE-2012-2055 suppression to `Microsoft.SourceLink.GitHub`
  10.0.401; that CVE concerns historical GitHub Enterprise behavior, not Source
  Link. Expiry dates are unchanged and all other versions and vulnerabilities
  remain scanned.
* Dependabot commit messages use the prefix `chore` with the dependency scope,
  producing `chore(deps): ...` instead of `chore(deps)(deps): ...`.

### Compatibility

* This is a backward-compatible patch release focused on dependency servicing,
  security hardening, repository automation, test coverage, and documentation.
* The package ID, template identities, short name, supported options, public
  application surface, and `net10.0` target remain unchanged.

## 2.11.0 - 2026-09-26

### Added

* Published versioned audit-completion contract vectors under
  `contracts/audit-completion/v1/` for external adapters. The vectors are
  generated through production manifest, hashing, outbox staging, and dispatch
  code, and a contract test fails when that behavior drifts. The repository-only
  directory documents the compatibility policy for additive fields, breaking
  changes, schema versions, and canonical hash changes. It is not included in
  generated projects.

### Changed

* Updated the repository-pinned DocFX tool from 2.78.5 to 2.81.0.
* Completed the AsiBackbone 6.0 and Learning 1.0 alignment review, updated
  current terminology, and confirmed that NCAT remains compatible with its 2.x
  public and generated-template contracts.
* **Behavior change:** audit value canonicalization used by the `Hash`,
  `HmacSha256`, and `Truncate` dispositions now renders `byte[]` values as hex,
  collections as JSON arrays of canonical elements, and `DateTime` /
  `DateTimeOffset` values in round-trip (`O`) format. Digests for these types
  differ from earlier releases; string and numeric digests are unchanged.
* Clarified that the `Hash` disposition is an unkeyed integrity digest with no
  confidentiality for low-entropy values; use `HmacSha256` instead.
* **Behavior change for adopters:** MVC now validates antiforgery tokens on
  every unsafe request (`POST`, `PUT`, `PATCH`, `DELETE`) through a global
  `AutoValidateAntiforgeryTokenAttribute`. Actions that must accept requests
  without a token, such as token-authenticated APIs that do not use cookies,
  need `[IgnoreAntiforgeryToken]`.
* **Behavior change:** claims transformation now returns a new principal
  instead of editing the incoming one, and sets each identity's `NameClaimType`
  and `RoleClaimType` to `application:name` and `application:role`, so
  `User.Identity.Name`, `User.IsInRole`, and `[Authorize(Roles = "...")]` keep
  working when `RemoveOriginalClaims` is enabled.
* Paths in `SecurityHeaders:ExcludedPathPrefixes` (`/health`, `/metrics`) now
  still receive `X-Content-Type-Options: nosniff`.
* HSTS is implemented by `UseApplicationHsts()` in `SecurityHeadersExtensions`
  and invoked from the same slot in `UseProblemDetails()`; the pipeline order is
  unchanged.
* Authorization policies are built from the bound and validated
  `ApplicationAuthorizationOptions` instead of a separate configuration snapshot
  read at registration.
* `ApplicationSecurityHeadersOptions.SectionName` and
  `ApplicationRequestLoggingOptions.SectionName` are now `const`.

### Fixed

* Audit actor attribution (`HttpContextCurrentActorAccessor` and
  `HttpContextApplicationAuditContextAccessor`) now reads the normalized
  `application:subject` claim first. With `RemoveOriginalClaims` enabled,
  authenticated users were previously recorded as `Remote IP: ...`.

* Audit reconciliation runs now persist findings in a single transaction inside
  the execution strategy (or join a caller-owned transaction), guard every
  finding update with its `ConcurrencyStamp`, and insert findings only when the
  key is absent. A concurrent writer now causes a `DbUpdateConcurrencyException`
  and a full rollback instead of a last-writer-wins or partially applied run.
* `byte[]` audit values no longer canonicalize to the literal `System.Byte[]`,
  which made every binary value hash and truncate to the same constant.
* Audit reconciliation no longer loads every audit record without a mutation
  batch id on each pass. Those records are now read newest first and capped by
  the new `MaximumMalformedRecordsPerRun` option (default 1000, range 1-10000).

### Security

* Updated the narrowly scoped, time-bounded OWASP Dependency-Check
  suppressions for `OpenTelemetry.Extensions.Hosting` and
  `OpenTelemetry.Exporter.OpenTelemetryProtocol`, and
  `OpenTelemetry.Instrumentation.AspNetCore` 1.19.0, plus
  `OpenTelemetry.Instrumentation.Http` 1.18.0. CVE-2026-54285 affects the
  JavaScript `@opentelemetry/core` package, not these .NET NuGet packages; all
  other package versions and vulnerabilities remain scanned.

## 2.10.0 - 2026-09-19

### Added

* Added durable, release-attached SBOM, provenance, digest, checksum, and
  verification evidence for the exact NuGet package and OCI image.
* Added a fail-closed release evidence manifest and automated asset validation.
* Added a dated decision record for deferred NuGet package signing with an
  assigned owner, mandatory review date, and re-evaluation criteria.
* Added an `application-database` readiness check, tagged `ready` and `database`, that reports whether the application database accepts connections. It is registered when EF Core data access is enabled. `ProjectTemplate:HealthChecks:DatabaseReadinessCheckEnabled` (default `true`) is read each time the check runs; when it is `false`, the check reports `Healthy` without contacting the database. Previously `/health/ready` ran no checks and always reported `Healthy`.
* Added the anonymous `/health/audit-integrity` endpoint, which runs checks tagged `audit`.
* Added `ApplicationAuditReconciliationOptions.HealthStaleRunThreshold`. It defaults to three times `Interval` and must be greater than `Interval`.
* Added `ProjectTemplate:RateLimiting:IPv6PartitionPrefixLength` (default `64`, valid range 1–128) and `ProjectTemplate:RateLimiting:ConcurrencyPolicy:PartitionByClient` (default `true`).

### Changed

* Enabled `TreatWarningsAsErrors` and `CodeAnalysisTreatWarningsAsErrors` in
  `Directory.Build.props` for the repository and generated projects, so
  compiler, analyzer, and code-style warnings now fail the build.
* Distinguished permanent GitHub Release evidence from temporary Actions
  artifacts and separated NuGet publishing identity from OCI image signing.
* **Behavior change for adopters:** applications that add inline `style` attributes or `<style>` blocks to their own views will have those styles blocked by the browser after upgrading. Either move the styles into static stylesheets (preferred), use nonce- or hash-based `style-src` sources, or restore the previous allowance through configuration:

  ```json
  "ProjectTemplate": {
    "SecurityHeaders": {
      "ContentSecurityPolicy": "default-src 'self'; base-uri 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; img-src 'self' data:; script-src 'self'; style-src 'self' 'unsafe-inline';"
    }
  }
  ```

  Setting a value in `appsettings.json` or an environment-specific settings file overrides the code default. JavaScript that sets styles through the CSSOM (for example `element.style.display`) is not affected by `style-src`.

* **Behavior change for adopters:** in deployments where `RemoteIpAddress` is unavailable (for example, some Unix domain socket or in-process hosting arrangements), all unresolved clients now share the global and fixed-window permits. Heavy traffic can produce `429` responses across those clients. Resolve client identity through trusted forwarded headers, or, only when an upstream gateway already enforces limits, restore the previous behavior:

  ```json
  "ProjectTemplate": {
    "RateLimiting": {
      "UseSharedUnknownClientPartition": false
    }
  }
  ```

* Callers of `RecordRemediationAsync` should handle `DbUpdateConcurrencyException` by reloading the finding and deciding whether to retry.
* **Behavior change for API clients:** `429 Too Many Requests` responses for API-shaped requests are now `application/problem+json` Problem Details written through `IProblemDetailsService`, consistent with other error responses. The body contains `type`, `title`, `status`, `detail`, `instance`, `traceId`, `requestId`, and `correlationId` (plus `spanId` when an activity is present). The previous `{ "error", "statusCode", "traceId" }` shape is no longer returned. Clients that parsed `error` or `statusCode` should read `title`, `detail`, or `status` instead.
* Requests that are not API-shaped now receive a short `text/plain` rejection body instead of JSON. `HEAD` requests receive no body. Rejections intentionally do not re-execute the browser error page, so rejected requests stay inexpensive under load.
* `Retry-After` continues to be sent when the limiter reports a retry interval.
* **Behavior change for adopters with custom authentication schemes:** a custom external provider must be registered with a display name to appear on the login page and be challengeable through `/External/Challenge`. A displayed scheme configured as the default authenticate, sign-in, or sign-out scheme is treated as a local scheme and is no longer challengeable.
* Security-critical coverage floors are now stricter than the repository gate. `defaultMinimumLineCoverage` is raised from 60% to 75% and `defaultMinimumBranchCoverage` from 40% to 60%. Explicit per-file floors below those values were raised to match: `PersistenceTimestamp.cs` line 60% to 75%, and branch floors of 50% to 60% for `ProblemDetailsRequestClassifier.cs`, `PersistenceStringCanonicalizer.cs`, `PersistenceStringComparisonNormalizer.cs`, and `PersistenceTimestamp.cs`.
* `Assert-SecurityCriticalCoverage.ps1` accepts `-RepositoryLineCoverageThreshold`. CI passes `COVERAGE_THRESHOLD`, and the script fails when any effective line floor is below the repository gate or any per-file branch floor is below the default.
* Added `ExternalAuthenticationProviderSchemes.cs` and `DataProtectionServiceExtensions.cs` to the security-critical coverage list.
* **Behavior change for adopters enabling OIDC:** applications that call downstream APIs with provider tokens must set `SaveTokens` to `true` explicitly. The provider is disabled in the default scaffold, so no generated application changes behavior without that step.
* The audit-completion outbox and audit reconciliation workers now back off after consecutive failures. The delay doubles for each additional consecutive failure, capped by the new `MaximumCycleRetryDelay` option (five minutes for the outbox, thirty minutes for reconciliation), and returns to the normal interval after a success. Failure log entries (`19100`, `19110`) now report `ConsecutiveFailureCount` and `RetryDelaySeconds`. Per-entry delivery retries are unchanged and still governed by `BaseRetryDelay`, `MaxRetryDelay`, and `MaxRetryAttempts`.
* Startup validation rejects a `MaximumCycleRetryDelay` shorter than the worker's interval.
* CI Harden-Runner steps now read their policy from the `EGRESS_POLICY` workflow variable, which still defaults to `audit`, and carry the allow-lists each job is expected to need. A `workflow_dispatch` input runs the workflow in `block` mode so the lists can be trialed before the default changes.
* Documented `Strict-Transport-Security` as an intentional middleware omission, named the layer that owns HSTS, and added `max-age`, `includeSubDomains`, `preload`, and rollback decisions to the production deployment checklist.
* Relocated community, governance, maintainer, support, release, and asset-notice documents to `.github/` and consolidated overlapping community and maintainer files. Content is unchanged; GitHub resolves community health files from `.github/` identically to the repository root.
* Reordered the README so installation commands and the default security posture precede project goals, and consolidated the AsiBackbone boundary and documentation-ownership sections into a single related-projects block.

* **Behavior change for adopters using audit reconciliation:** `application-audit-integrity` is now tagged `audit` and `integrity` instead of `ready`, `audit`, and `integrity`, and is served by `/health/audit-integrity`. A critical audit finding no longer removes every replica from load balancing through `/health/ready`. Move audit alerting to `/health/audit-integrity`. `/health` still runs every registered check.
* **Behavior change for adopters using audit reconciliation:** the audit integrity check now reports `Degraded` when reconciliation has not completed a run in the current process, or when its last successful run is older than `HealthStaleRunThreshold`. Previously a stopped or failing worker left the check reading zero findings and `Healthy` indefinitely. Freshness is evaluated only when `RunWorker` is `true`.
* **Behavior change for adopters:** `/health/ready` now fails when EF Core data access is enabled and the database is unreachable. For SQLite, a database file that has not been created yet counts as unreachable, so apply migrations before a local instance reports ready. Set `ProjectTemplate:HealthChecks:DatabaseReadinessCheckEnabled` to `false` when another component owns database readiness.
* **Behavior change for adopters:** IPv6 clients are now rate limited by /64 prefix rather than by full address, so rotating addresses within one prefix no longer bypasses per-client limits. IPv4 and IPv4-mapped IPv6 clients are still limited per IPv4 address. Set `IPv6PartitionPrefixLength` to `128` to restore per-address partitioning.
* **Behavior change for adopters using the `concurrency` policy:** permits are now partitioned by endpoint and client instead of by endpoint only, so one client can no longer exhaust an endpoint's concurrency for every other client. Set `ConcurrencyPolicy:PartitionByClient` to `false` to restore one shared pool per endpoint.
* **Behavior change for adopters:** a configured `ExcludedPathPrefixes` list for security headers or request logging now replaces the code defaults instead of being appended to them, so configuration can remove a default exclusion. Blank entries are ignored, which lets a later configuration source remove an inherited entry by setting its index to an empty string; a blank entry therefore no longer fails options validation. Previously the shipped `appsettings.json` values were appended to identical code defaults, producing duplicates, and no default could be removed through configuration.
* **Behavior change for adopters:** the authentication cookie is now named `__Host-ProjectTemplate.Web.Authentication` with `Path=/` whenever it is always `Secure`, binding the session to the exact issuing host. Existing sessions end once after upgrading because the cookie name changes. The Development-only `AllowInsecureHttp` override keeps the unprefixed `.ProjectTemplate.Web.Authentication` name.
* Updated `SUPPORT.md` to reflect published release `2.10.0` as the current stable and feature-complete `2.x` baseline.

### Fixed

* Backfilled release `2.9.0` from its retained original container evidence and exact public NuGet package, with regenerated evidence explicitly labeled.
* `ApplicationAuditReconciler.RecordRemediationAsync` now records a remediation atomically. The finding status update and the remediation insert run in one transaction inside the EF Core execution strategy, so a failure in either statement leaves neither written. When the caller already owns an EF Core transaction, the method joins it and leaves commit or rollback to the caller.
* `RecordRemediationAsync` now guards the finding update with the `ConcurrencyStamp` that was read. If a reconciliation run or another remediation changes the finding first, the method throws `DbUpdateConcurrencyException`, writes nothing, and the caller can reload and retry. Previously the later write silently overwrote the earlier one.
* Remediation request fields (`ActionCode`, `ActorId`) are now validated before any database work begins.
* The rate-limit rejection log entry now uses its reserved event ID `ApplicationLogEventIds.RateLimitRejectedRequest` (`6100`). It previously used a literal `6001`, which collided with `StatusCodePageRoutedToErrorPage`.
* The unknown-client fallback warning now uses the named constant `ApplicationLogEventIds.RateLimitClientPartitionFallback`; its value remains `6002`.

### Security

* Made release evidence verifiable against the exact published package and image rather than against rebuilt or inferred artifacts.
* Retained the deferred NuGet author-signing decision as an explicit, dated, owned record rather than an undocumented gap.
* Tightened the default `Content-Security-Policy` by removing `'unsafe-inline'` from `style-src`. The default policy is now:

  ```text
  default-src 'self'; base-uri 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; img-src 'self' data:; script-src 'self'; style-src 'self';
  ```

  The change applies to the `ApplicationSecurityHeadersOptions` code default, the repository `appsettings.json`, and the generated template `appsettings.json`. The template's own views and pages contain no inline `style` attributes or `<style>` blocks.

* Rate limiting now fails closed for clients without a resolved `RemoteIpAddress`. `UseSharedUnknownClientPartition` defaults to `true` in the options code default, the repository `appsettings.json`, and the generated template `appsettings.json`, so unresolved clients share one rate-limited fallback partition. Previously each unresolved request received its own partition, which effectively left those clients unlimited.
* The unknown-client fallback warning (event ID `6002`) is now written at most once per minute and includes `SuppressedWarningCount`. Previously a deployment that never resolved client IP addresses wrote one warning per request.
* Rate-limit rejection log entries (event ID `6100`) no longer record the client IP address unless `ProjectTemplate:RequestLogging:IncludeRemoteIpAddress` is `true`. Previously the rejection log wrote the address unconditionally, contradicting the privacy default applied to request logs.
* Error-page log entries (event IDs `6000` and `6001`) now follow the same rule. Both previously recorded the remote IP address unconditionally.
* Added `RequestLoggingPrivacy.GetLoggableRemoteIpAddress` so diagnostic log entries written outside the request-logging middleware apply `IncludeRemoteIpAddress` consistently.
* `/External/Challenge` now accepts only schemes that the login page offers. A scheme is selectable when it has a display name and is not the cookie session scheme or the default authenticate, sign-in, or sign-out scheme. Previously any registered scheme other than `Cookies` could be challenged, including schemes registered without a display name such as bearer-token or test schemes. The login page and challenge endpoint now share one rule in `ExternalAuthenticationProviderSchemes`.
* Data Protection key-ring files can now be encrypted at rest with a certificate. Set `ProjectTemplate:DataProtection:KeyEncryptionCertificatePath` to a PKCS#12 certificate that includes its private key, and supply `KeyEncryptionCertificatePassword` from a secret store. The same certificate is registered for decryption so encrypted key rings work on Linux and macOS without a certificate store.
* Startup fails when the key-encryption certificate is missing, has no private key, or when a certificate password is configured without a certificate path.
* Outside Development, startup now warns when the Data Protection key-ring path is relative to the content root (event `1003`) and when no key-encryption certificate is configured (event `1004`).
* The base `appsettings.json` no longer ships permissive development values. `AllowedHosts: "*"` moved to `appsettings.Development.json`, and the LocalDB `ApplicationSqlServer` connection string with `TrustServerCertificate=True` moved there as well. The base file keeps an encrypted placeholder (`Encrypt=True;TrustServerCertificate=False`) so the SQL Server scaffold still starts.
* Outside Development, startup now warns (event `1005`) when `AllowedHosts` is absent or set to `*`, because ASP.NET Core host filtering then accepts any `Host` header.
* `ProjectTemplate:Authentication:Providers:OpenIdConnect:SaveTokens` now defaults to `false`. Saved tokens travel with the authentication cookie on every request, grow the cookie, and keep access, identity, and refresh tokens on the client.

### Documentation

* Updated the security header contract table, configuration example, and expected response header sample in `docs/articles/security-headers.md` to reflect the tightened default policy.
* Rewrote the unknown-client fallback section of `docs/articles/rate-limiting.md` to describe the shared default, the risk of each mode, and warning throttling.
* Updated `docs/articles/rate-limiting.md` with the Problem Details and plain-text rejection shapes, the reasoning for not rendering the error page, and rejection log privacy.
* Updated `docs/articles/error-handling.md` to remove `429` from the error-page status list, explain the rate-limit exception, and correct the example log line (`TraceIdentifier`, null remote IP address by default).
* Updated `docs/articles/logging.md` to state that `IncludeRemoteIpAddress` also governs rate-limit and error-page log entries, and removed a duplicated `IncludeRemoteIpAddress` key from the configuration example.
* Added key-ring encryption, certificate constraints, and startup posture warnings to `docs/articles/deployment.md`, with a production checklist item.
* Documented the security-critical floor rules and the repository-gate check in `docs/articles/build-quality.md`.
* Documented the moved development values and the `1005` warning in `docs/articles/configuration.md`.
* Documented the `SaveTokens` trade-off in `docs/articles/authentication-hardening.md` and updated the example in `docs/articles/authentication.md`.
* Documented worker backoff in `docs/articles/audit-reconciliation.md`.
* Added a Runner Egress Policy section to `docs/articles/build-quality.md` describing the trial procedure for block mode.

### Tests

* Updated `DefaultSecurityHeaders_AreApplied` to expect the tightened policy.
* Added `SecurityHeadersOptions_CodeDefault_UsesStrictContentSecurityPolicy` and `SecurityHeadersOptions_MissingConfigurationSection_ResolvesCodeDefaultContentSecurityPolicy` so the code default is verified independently of `appsettings.json`.
* Removed the unused `FindOptionsValidationException` helper from `SecurityHeadersTests`.
* Added remediation tests for insert-failure rollback, concurrent modification, caller-owned transaction joining, and request validation before writes.
* Added rate-limiting tests for the shared fallback default, explicit per-request mode, the options code default, warning throttling with suppressed counts, and throttle argument validation. The configuration binding test now binds `false` to prove configuration overrides the default.
* Replaced the JSON rejection-shape test with `RejectedRequest_ApiShaped_ReturnsProblemDetails` and added `RejectedRequest_BrowserShaped_ReturnsPlainTextWithoutRenderingErrorPage`.
* Added rejection log tests confirming the remote IP address is omitted by default and included only when request logging opts in.
* Added `RequestLoggingPrivacyTests` covering the default, opt-in, unregistered-options, and missing-request-services cases.
* Added external challenge tests for schemes without a display name, a displayed default sign-in scheme, and case-mismatched provider names, plus a login page test confirming non-challengeable schemes are not rendered.
* Added Data Protection tests for certificate-encrypted key rings with cross-instance round trip, a missing certificate file, and a password without a certificate path.
* Added startup posture tests for Data Protection warnings in Production, Staging, and Development. Existing posture tests supply a compliant Data Protection configuration so each observes only its own warning.
* Added startup posture tests for wildcard, absent, and Development `AllowedHosts`.
* Added `BackgroundServiceRetryDelayTests` covering the normal interval, doubling, the cap, a maximum below the interval, and invalid arguments.

### Compatibility

* This is a backward-compatible minor release within the stable `2.x` package
  line.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template identity remains `AsiBackbone.NetCoreApplicationTemplate.CSharp`,
  the group identity remains `AsiBackbone.NetCoreApplicationTemplate`, and the
  short name remains `netcoreapp-template`.
* Supported template options and generated runtime behavior remain unchanged.
* Existing projects generated from earlier releases are not modified
  automatically.
* The target framework remains `net10.0`.
* Newly generated projects treat compiler, analyzer, and code-style warnings as
  build errors. Consumers who prefer warning-level diagnostics can override
  `TreatWarningsAsErrors` in the generated `Directory.Build.props`.

### Notes

* The `2.x` line is feature-complete as of this release. Subsequent releases are
  limited to security fixes, dependency servicing, and documentation
  corrections.

## 2.9.0 - 2026-09-11

### Added

* Added a complete CI matrix for all six supported `authProvider` and
  `dbProvider` combinations, including option-specific scaffold assertions,
  locked restore, Release build, and generated test execution.
* Added a repository security profile documenting the effective v2.x
  solo-maintainer controls, protected publishing boundaries, emergency bypass
  procedure, secret-pattern policy, and transition criteria for additional
  maintainers.
* Added `CODE_OF_CONDUCT.md` and `GOVERNANCE.md`, with community standards,
  project roles, decision authority, release responsibility, and succession
  expectations linked from the repository's contribution surfaces.
* Added repository-level assertions that authentication, fallback authorization,
  database-provider configuration, connection-string selection, and migration
  content match each generated template option combination.

### Changed

* Updated `Microsoft.SourceLink.GitHub` from `10.0.301` to `10.0.303` and
  refreshed affected lock files.
* Updated the pinned .NET SDK container image to `10.0.401` and refreshed the
  pinned ASP.NET Core runtime image digest.
* Aligned OWASP Dependency-Check with the repository's `global.json` SDK policy.
* Reconciled `main` protection, secret scanning, push protection, publishing
  environment, CODEOWNERS, and short-lived branch-retention guidance with the
  repository's current v2.x operating model.
* Made the published documentation site the canonical package project URL and
  aligned repository, package, support, and contribution links with the
  AsiBackbone organization namespace.
* Reorganized documentation ownership and navigation so current implementation,
  operations, maintainer evidence, and historical material are clearly
  separated while existing URLs remain available.
* Updated pinned GitHub Pages deployment dependencies and scanner annotations.
* Updated release, package, citation, documentation, Kubernetes, and
  template-packaging metadata for release `2.9.0`.

### Fixed

* Corrected the Source Link dependency affected by CVE-2026-62900.
* Corrected generated-template exclusion rules so repository-only code of
  conduct and governance files cannot leak into consumer scaffolds.
* Corrected documentation and workflow paths reported by code scanning so
  findings resolve to repository-relative files.

### Security

* Updated Source Link to the patched release for CVE-2026-62900.
* Documented the fail-closed repository-host security profile and the limits of
  controls that repository-local CI cannot enforce by itself.
* Preserved protected NuGet Trusted Publishing, container publication,
  provenance, dependency review, CodeQL, and secret-scanning boundaries.

### Compatibility

* This is a backward-compatible minor release within the stable `2.x` package
  line.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template identity remains `AsiBackbone.NetCoreApplicationTemplate.CSharp`,
  the group identity remains `AsiBackbone.NetCoreApplicationTemplate`, and the
  short name remains `netcoreapp-template`.
* Supported template options and generated runtime behavior remain unchanged.
* Existing projects generated from earlier releases are not modified
  automatically.
* The target framework remains `net10.0`.

## 2.8.0 - 2026-09-06

### Added

* Added persistent ASP.NET Core Data Protection key-ring configuration with a stable application discriminator, durable Docker Compose storage, and a shared Kubernetes volume example.
* Added checked-in NuGet lock files to generated projects and locked-mode restore validation for repository, scaffold, and Docker builds.
* Added a configurable `DeprecatedVersionSunset` API-versioning option; deprecated endpoints omit the `Sunset` header until a consuming application supplies a meaningful date.
* Added complete shared-layout rendering for login, access-denied, and browser error views.
* Added template-content overlay, scaffold-reference, package-lock, and repository-lint validation to prevent generated-output drift and maintainer-only content leakage.
* Added pinned Trivy scanning for the exported release container image and automated base-image dependency tracking.

### Changed

* Moved the pinned .NET SDK feature band to `10.0.400` across repository, generated-project, container, CI, and documentation surfaces.
* Aligned the internal template identity and group identity with the `AsiBackbone` organization namespace while preserving the public package ID and template short name.
* Changed production forwarded-header validation to require explicit trusted proxy or network configuration by default when forwarded client addresses and rate limiting are enabled.
* Changed generated SQL Server scaffolds to omit SQLite-specific migration source and migration tests.
* Changed request logging to exclude user names and remote IP addresses by default and changed the built-in external-login audit policy to mask contact fields.
* Changed repository-only coverage and lint tests so they are not distributed into consumer scaffolds; generated tests now inherit each scaffold's own authentication posture.
* Added uppercase project-name replacement so environment-variable and Docker Compose identifiers no longer retain `PROJECTTEMPLATE` tokens.
* Updated GitHub Actions dependencies and pruned stale dependency-scan suppressions and unused package entries.
* Updated release, package, citation, documentation, Kubernetes, and template-packaging metadata for release `2.8.0`.

### Fixed

* Corrected Data Protection behavior across restarts and replicas by persisting keys outside the application container filesystem.
* Corrected the default authentication sign-in guidance so the cookie handler is not described as a credential-verification flow.
* Removed duplicate error-handling middleware registration and made the advertised Problem Details test endpoint routable.
* Restricted the error route to pipeline-routed requests and prevented callers from choosing arbitrary response status codes through its route value.
* Realigned template content with repository `appsettings.json` so rate-limit fallback settings reach generated projects.
* Removed the stale generated SQL migration script from repository, package, and scaffold output.
* Corrected asset license notices and ensured the consumer-facing license inventory is packaged and scaffolded.
* Removed the dangling `CITATION.cff` solution item from generated solutions.
* Removed the unused authenticated GitHub Packages source from repository restore configuration.
* Corrected CI template cleanup to uninstall by package ID and fail visibly when cleanup fails.
* Excluded SQLite database files and sidecars from recursive package inputs.

### Security

* Made persistent Data Protection keys an explicit deployment surface so authentication cookies and other protected payloads remain valid across restarts and replicas.
* Made missing production proxy trust fail fast by default instead of allowing misleading client-IP logging and rate-limit partitioning.
* Reduced default personal-data retention in audit rows and request logs.
* Enforced central transitive package pinning so the secured `System.Drawing.Common` version cannot fall back to the vulnerable `4.7.0` dependency selected by the SAML dependency chain.
* Added release-container vulnerability scanning and prevented local SQLite artifacts from entering template packages.

### Compatibility

* This is a backward-compatible minor release within the stable `2.x` package line.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template short name remains `netcoreapp-template`, and supported template options remain unchanged.
* The internal template identity changes to `AsiBackbone.NetCoreApplicationTemplate.CSharp`, and the group identity changes to `AsiBackbone.NetCoreApplicationTemplate`.
* Existing projects generated from earlier releases are not modified automatically.
* New production deployments that process forwarded client addresses must configure trusted proxies or networks, or deliberately opt out of strict startup validation.
* Consumers that require user-name or remote-IP request logging must now opt in explicitly and apply appropriate retention controls.
* Deprecated API versions emit a `Sunset` header only after the consuming application configures a date.

## 2.7.0 - 2026-08-30

### Added

* Added an explicit cross-repository documentation ownership contract establishing AsiBackbone/Learning as the canonical educational source while keeping NCAT authoritative for template behavior, configuration, generated output, runtime contracts, ADRs, releases, and repository-specific implementation decisions.
* Added a documentation ownership inventory and dedicated API documentation landing surface to make NCAT's implementation-focused documentation boundaries easier to navigate.
* Added automated DocFX documentation link validation with Lychee, including NCAT-to-Learning and Learning-to-NCAT guardrails, URL-continuity checks, pull-request validation, manual execution, and scheduled link-rot checks.
* Added repository-level NuGet lock-file coverage to strengthen deterministic restore and dependency reproducibility.

### Changed

* Reorganized DocFX information architecture and consolidated the top navigation around template usage, implementation, operations, API reference, and project resources.
* Refocused authentication, authorization, configuration, data-access, middleware, logging, telemetry, health-check, forwarded-header, security-header, rate-limiting, error-handling, and optional application-layer guidance on NCAT's concrete implementation, with broader architectural teaching deferred to AsiBackbone/Learning.
* Migrated the NCAT test suite from xUnit v3 to xUnit v4 and updated the associated Microsoft.NET.Test.Sdk, test dependencies, test configuration, and dependency lock files.
* Updated ASP.NET Core, OpenTelemetry, testing, and GitHub Actions dependencies while preserving the established NCAT 2.x template contract.
* Updated release, package, citation, documentation, and Kubernetes example metadata for release `2.7.0`.

### Fixed

* Corrected DocFX source-link remapping in the documentation validation workflow so generated source links resolve to the underlying Markdown files instead of being interpreted as directories.

### Security

* Added a narrowly scoped, time-bounded OWASP Dependency-Check suppression for CVE-2026-54285 when it is incorrectly associated with the .NET `OpenTelemetry.Exporter.OpenTelemetryProtocol` NuGet package; the referenced vulnerability applies to the JavaScript OpenTelemetry implementation.
* Retained normal scanning for other vulnerabilities and package versions rather than applying a broad CVE suppression.

### Compatibility

* This is a backward-compatible minor release within the stable `2.x` package line.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template short name remains `netcoreapp-template`.
* The internal template and template-group identities remain unchanged.
* Supported template options and the generated scaffold structure remain unchanged.
* No intentional breaking change is introduced to NCAT's public application surface or configuration contract.

## 2.6.2 - 2026-08-22

### Security

* Updated the pinned ASP.NET Core .NET 10 runtime container image to the patched .NET 10.0.11 servicing image, addressing CVE-2026-62901 detected by the release container vulnerability gate.

### Changed

* Updated release, package, citation, documentation, and Kubernetes example metadata for release `2.6.2`.

### Notes

* This is a backward-compatible security patch release.
* No NetCoreApplicationTemplate public API, template option, configuration surface, generated scaffold structure, package identity, template identity, or intended application behavior changes are introduced by this release.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template short name remains `netcoreapp-template`.

## 2.6.1 - 2026-08-22

### Changed

* Updated `Asp.Versioning.Mvc` from `10.0.0` to `10.2.1`, incorporating backward-compatible API versioning fixes, analyzers, and supporting improvements.
* Updated Entity Framework Core packages from `10.0.10` to `10.0.11`.
* Updated `Microsoft.Extensions.Configuration.Abstractions` from `10.0.10` to `10.0.11`.
* Updated GitHub Actions security, analysis, provenance, and workflow-hardening dependencies, including CodeQL, Harden Runner, build provenance attestation, and Zizmor tooling.
* Updated the ReportGenerator .NET tool from `5.5.10` to `5.5.11`.
* Refreshed NuGet dependency lock files for the updated dependency graph.
* Updated release, package, citation, documentation, and Kubernetes example metadata for release `2.6.1`.

### Fixed

* Normalized `.config/dotnet-tools.json` line-ending handling to prevent false-positive working-tree modifications on Windows.

### Notes

* This is a backward-compatible patch release focused on dependency servicing, build and security tooling maintenance, and repository hygiene.
* No NetCoreApplicationTemplate public API, template option, configuration surface, generated scaffold structure, package identity, template identity, or intended runtime application behavior changes are introduced by this release.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template short name remains `netcoreapp-template`.

## 2.6.0 - 2026-08-07

### Changed

- Migrated repository and release metadata from `cdcavell/NetCoreApplicationTemplate` to `AsiBackbone/NetCoreApplicationTemplate` following the repository transfer to the AsiBackbone organization.
- Migrated the canonical repository-maintained container image from `ghcr.io/cdcavell/netcoreapplicationtemplate` to `ghcr.io/asibackbone/netcoreapplicationtemplate`.
- Updated Kubernetes examples and container publishing documentation to use the organization-owned GHCR namespace.
- Updated the GitHub Packages source from the personal `cdcavell` namespace to the `AsiBackbone` organization namespace.
- Updated repository, package, citation, generated-scaffold, documentation, security, and deployment references for the new organization location.
- Updated GitHub CodeQL Action usage from `4.37.3` to `4.37.4`.
- Updated the Docker Login Action used by container publishing to `4.6.0`.

### Fixed

- Corrected stale repository ownership and documentation references following the repository transfer.
- Corrected generated scaffold upstream references so newly created applications point to the current repository and documentation site.

### Notes

- This is a backward-compatible minor release focused on repository and distribution ownership migration.
- No template source behavior, generated scaffold structure, NuGet package identity, template identity, configuration surface, or runtime application behavior changes are intended.
- Existing previously published images under `ghcr.io/cdcavell/netcoreapplicationtemplate` are not modified by this release.

## 2.5.0 - 2026-08-02

### Added

* Added `ProjectTemplate:DataAccess:Diagnostics` as an explicit EF Core diagnostics configuration surface.
* Added `ProjectTemplate:DataAccess:Diagnostics:EnableDetailedErrors` for opt-in EF Core detailed error diagnostics.
* Added `ProjectTemplate:DataAccess:Diagnostics:EnableEfCoreTraceBridge` for opt-in forwarding of EF Core simple logging through `ILogger<ApplicationDbContext>` at `Trace` level.
* Added dedicated EF Core diagnostics documentation covering standard EF Core logging, detailed errors, the optional trace bridge, sensitive-data logging boundaries, and recommended operational use.
* Added regression coverage verifying EF Core diagnostics behavior for both scoped `ApplicationDbContext` instances and contexts created through `IDbContextFactory<ApplicationDbContext>`.

### Changed

* Changed EF Core detailed errors from always enabled to explicitly opt-in, with `EnableDetailedErrors` defaulting to `false`.
* Changed the custom EF Core `LogTo(...)` trace bridge from always enabled to explicitly opt-in, with `EnableEfCoreTraceBridge` defaulting to `false`.
* Moved optional EF Core diagnostics configuration into the infrastructure data-access registration so scoped and factory-created contexts receive the same settings.
* Preserved the `ApplicationSaveChangesInterceptor` independently of optional diagnostic settings so auditing, canonicalization, mutation manifests, and other save-pipeline behavior remain active when diagnostics are disabled.
* Preserved EF Core's standard `Microsoft.Extensions.Logging` integration as the normal production logging path.
* Updated OpenTelemetry ASP.NET Core and HTTP instrumentation to `1.17.0`.
* Updated `SQLitePCLRaw.bundle_e_sqlite3` to `3.0.4`.
* Updated GitHub Actions dependencies including checkout, .NET setup, CodeQL, OpenSSF Scorecard, Zizmor, and Docker registry authentication tooling.
* Refreshed NuGet dependency lock files for the updated dependency graph.
* Updated repository, package, template-packaging, citation, Zenodo, and Kubernetes example metadata for release `2.5.0`.

### Security

* Hardened the Kubernetes deployment example with a `RuntimeDefault` seccomp profile.
* Configured the Kubernetes workload to run as a non-root application-specific UID/GID (`10001`).
* Configured the Kubernetes container to drop all Linux capabilities.
* Enabled a read-only container root filesystem while retaining explicitly writable data and logging volumes.
* Added CPU and memory requests and limits to the Kubernetes example.
* Disabled automatic Kubernetes service-account token mounting because the sample application does not require Kubernetes API access.
* Changed the Kubernetes example to always check the registry for its version-pinned image on pod startup.
* Kept EF Core sensitive-data logging disabled when either of the new diagnostic options is enabled; detailed errors and the trace bridge do not implicitly enable `EnableSensitiveDataLogging()`.

### Compatibility

* This is a backward-compatible minor release within the stable `2.x` package line.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template short name remains `netcoreapp-template`.
* The internal template and template-group identities remain unchanged.
* Supported template options remain unchanged.
* Existing projects generated from earlier releases are not modified automatically.
* Both new EF Core diagnostic settings default to `false` when omitted.
* Applications that do not opt into the new diagnostics retain normal EF Core `Microsoft.Extensions.Logging` behavior without the additional detailed-error or `LogTo(...)` diagnostic pipelines.
* The existing save-changes interceptor and persistence pipeline remain active regardless of the optional diagnostics configuration.


## 2.4.0 - 2026-07-20

### Added

* Added a framework-neutral audit accountability context for propagating actor, request, operation, retry-attempt, decision, tenant, organization, correlation, and distributed-tracing identifiers into EF Core mutation audit records.
* Added mutation batch identifiers and minimized mutation audit receipts so host applications can correlate persisted changes with external workflow, archive, SIEM, or governance records without copying audited entity values.
* Added host-replaceable audit value protection supporting include, mask, hash, omit, and truncate dispositions before audit values are persisted or included in canonical manifests.
* Added versioned, privacy-safe canonical mutation manifests with deterministic ordering, SHA-256 hashing, and independent retained-batch verification contracts.
* Added opt-in audited transaction coordination for atomically persisting business mutations, NCAT audit records, generated-value completion, mutation receipts, and optional database-local completion handoffs.
* Added support for joining existing EF Core transactions through savepoints while preserving explicit transaction ownership and rollback behavior.
* Added an opt-in, provider-neutral durable audit-completion outbox with stable idempotency keys, bounded retries, deferred delivery, terminal failure, and dead-letter handling.
* Added publisher adapter contracts and hosted dispatch support for delivering minimized mutation-completion receipts after the originating database transaction commits.
* Added audit-reconciliation services that compare retained audit batches with completion records and detect missing relationships, count mismatches, canonical manifest failures, malformed correlation, duplicate completion, stalled delivery, terminal failure, and dead letters.
* Added durable, minimized reconciliation findings with stable reason codes, severities, remediation states, and append-only remediation evidence.
* Added audit-integrity health checks and provider-neutral metrics for reconciliation findings, manifest failures, missing completions, delivery backlog, pending age, retries, and dead letters.
* Added forwarded-header trust startup diagnostics for deployments using forwarded client addresses with client-IP rate limiting.
* Added an optional `ProjectTemplate:ForwardedHeaders:RequireExplicitProxyTrust` setting that fails startup outside Development when forwarded client-IP processing is enabled without a configured trusted proxy or network.
* Added property-based tests for persistence string normalization and canonicalization invariants.
* Added NuGet dependency lock files and expanded locked-restore coverage.
* Added OpenSSF Scorecard, OpenSSF Best Practices, workflow-security, and dependency-scanning improvements.

### Changed

* Changed the default scaffold authorization posture so routed endpoints without authorization metadata require an authenticated user.
* Added `ProjectTemplate:Authorization:RequireAuthenticatedUserByDefault` and coordinated the setting with template authentication options.
* Changed `--authProvider none` into an explicit architectural opt-out that disables application authentication, cookie authentication, and the authenticated fallback authorization policy.
* Standardized authentication and authorization terminology throughout repository, package, generated-consumer, and DocFX documentation.
* Changed the local authentication cookie default from `CookieSecurePolicy.SameAsRequest` to `CookieSecurePolicy.Always`.
* Added an explicit `ProjectTemplate:Authentication:Cookie:AllowInsecureHttp` override for local Development and reject that override in all other environments.
* Isolated mutable SaveChanges audit state and completed mutation receipts by `ApplicationDbContext` instance.
* Added `IApplicationMutationAuditReceiptRegistry` for explicit receipt lookup when multiple factory-created contexts exist in one dependency-injection scope.
* Updated ASP.NET Core, Entity Framework Core, testing, observability, and supporting Microsoft package dependencies.
* Strengthened GitHub Actions token permissions, immutable action pinning, runner monitoring, dependency review, CodeQL, OWASP Dependency-Check, and release-evidence workflows.
* Expanded generated-template, migration, authorization, authentication, audit, Docker, and cross-platform smoke-test coverage.
* Updated repository, package, template-packaging, citation, and Zenodo metadata for release `2.4.0`.

### Fixed

* Fixed audit-state leakage risk when multiple `ApplicationDbContext` instances are used within the same dependency-injection scope.
* Fixed authentication cookies potentially lacking the `Secure` attribute when proxy or request-scheme configuration is incomplete.
* Fixed newly introduced routed endpoints being unintentionally public when authorization metadata was omitted.
* Fixed the risk of misleading client-IP logging and shared proxy rate-limit partitions by surfacing missing forwarded-header trust configuration.
* Removed obsolete controller and empty test placeholders from the generated template source surface.
* Corrected reviewed OWASP Dependency-Check cross-ecosystem false-positive handling while retaining narrowly scoped, time-bounded suppressions.

### Security

* Default generated applications now use a closed-by-default routed-endpoint authorization posture.
* Intentionally public routed endpoints must be explicitly marked with `[AllowAnonymous]`, `.AllowAnonymous()`, or equivalent anonymous metadata.
* Authentication cookies are secure by default independently of the application-perceived request scheme.
* Forwarded client addresses continue to be accepted only from explicitly trusted proxies and networks; NCAT does not parse or trust arbitrary raw `X-Forwarded-For` values.
* Audit completion, outbox, reconciliation, health, and metric surfaces retain only minimized identifiers, counts, hashes, state, timestamps, and bounded diagnostics rather than unrestricted audited values.
* Canonical manifest hashes prove correspondence with a retained protected-value batch but do not claim immutable storage, actor authenticity, legal compliance, transaction durability, or exactly-once delivery.

### Compatibility

* This is a backward-compatible minor release within the stable `2.x` package line.
* The public NuGet package ID remains `NetCoreApplicationTemplate`.
* The template short name remains `netcoreapp-template`.
* The internal template and template-group identities remain unchanged.
* Existing projects generated from earlier releases are not modified automatically.
* Audit transaction coordination, completion outbox, reconciliation workers, and strict forwarded-header trust validation remain opt-in.
* Applications that do not enable the new audit capabilities retain the existing direct `SaveChanges` and `SaveChangesAsync` paths.
* NCAT remains independent of AsiBackbone and does not require an external governance, archive, SIEM, or audit product.

## 2.3.1 - 2026-07-06

### Changed

* Changed centralized Problem Details exception mapping so plain `ArgumentException` is treated as an internal server fault instead of a bad request.
* Preserved `BadHttpRequestException` mapping to HTTP 400 for request-level malformed input failures.
* Updated Problem Details tests to verify status, title, and production detail-hiding behavior for both request-level and internal exception paths.
* Updated release metadata, package README examples, template packaging docs, citation metadata, and Zenodo metadata for `2.3.1`.

### Notes

* This is a patch release because it hardens exception classification and diagnostics without changing package identity, template identity, template options, or the default scaffold purpose.
* Internal/developer argument failures now contribute to server-error diagnostics instead of being misclassified as client bad-request traffic.

## 2.3.0 - 2026-07-03

### Added

* Added `UseSharedUnknownClientPartition` to make shared unknown-client rate-limit partitioning an explicit opt-in behavior.
* Added `UnknownClientPartitionKey` so the unresolved-client fallback partition key can be configured.
* Added warning logging when client IP partitioning falls back because `HttpContext.Connection.RemoteIpAddress` is unavailable.
* Added tests covering resolved client IP partitioning, default per-request fallback partitioning, explicit shared fallback partitioning, fallback warning logging, option binding, and fallback-key validation.

### Changed

* Changed unresolved-client rate-limit fallback behavior from a silent shared `"unknown-client"` bucket to a per-request fallback partition by default.
* Preserved client rate-limit partitioning against `HttpContext.Connection.RemoteIpAddress` rather than parsing raw `X-Forwarded-For` headers inside the rate limiter.
* Updated rate-limiting documentation to cover fallback partition behavior, production tuning, and forwarded-header trust requirements.
* Updated forwarded-header documentation to emphasize `KnownProxies` / `KnownNetworks`, middleware ordering, and the risk of trusting raw forwarded headers directly.
* Updated release metadata, package README examples, template packaging docs, citation metadata, and Zenodo metadata for `2.3.0`.

### Notes

* This is a minor release because it adds a new rate-limit configuration surface and changes unresolved-client fallback behavior while preserving the stable `2.x` package identity, template short name, template options, and default scaffold purpose.
* Production deployments behind proxies, load balancers, ingress controllers, CDNs, or gateways should verify forwarded-header trust configuration so rate limiting and request logging see the corrected client IP address.
* Set `ProjectTemplate:RateLimiting:UseSharedUnknownClientPartition` to `true` only when unresolved clients should intentionally share the configured unknown-client fallback bucket.

## 2.2.0 - 2026-06-29

### Added

* Added `IApplicationSaveChangesPipeline` and `ApplicationSaveChangesPipeline` to move EF Core save preparation out of `ApplicationDbContext` and into an application-owned persistence pipeline.
* Added `ApplicationSaveChangesInterceptor` as the composite EF Core save lifecycle interceptor for invoking the save pipeline through `SavingChanges` / `SavingChangesAsync` and `SavedChanges` / `SavedChangesAsync` hooks.
* Added EF Core save pipeline documentation covering default pipeline order, extension seams, audit lifecycle safety, and the decision to keep a composite interceptor by default.
* Added ADR 0004 documenting the decision to keep the composite SaveChanges interceptor until a concrete consumer or maintenance need justifies specialized interceptors.
* Added tests that verify sync and async save-pipeline invocation through `ApplicationDbContext`.
* Added branch-focused tests for `ApplicationSaveChangesInterceptor`, including constructor null-guard, non-`ApplicationDbContext`, and bounded after-save follow-up branches.

### Changed

* Reduced repeated EF Core `ChangeTracker` inspection by materializing Added/Modified/Deleted entries once and reusing that list across string canonicalization, lookup normalization, timestamp normalization, concurrency stamping, and audit entry creation.
* Reduced `ApplicationDbContext` save overrides to optimistic-concurrency exception handling around EF Core's native save flow.
* Kept `ConcurrencyStamp` as the default application-managed optimistic concurrency token and documented why that remains the portable SQLite / SQL Server baseline.
* Updated package icon and favicon image assets used for repository, NuGet package, and documentation branding.
* Updated release metadata, package README examples, template packaging docs, citation metadata, and Zenodo metadata for `2.2.0`.

### Notes

* This is a minor release because it introduces and documents a clearer EF Core save-pipeline extension seam while preserving the stable `2.x` package identity, template short name, template options, and default scaffold behavior.
* The default generated scaffold continues to use the same package identity, template identity, authentication options, data-access options, and local SQLite development path.
* SQL Server-only consumers may still replace the application-managed concurrency token with provider-native rowversion behavior when appropriate, but the template default remains provider-portable.

## 2.1.0 - 2026-06-27

### Added

* Added optional application and domain layer guidance for consumers who outgrow the default `Web` / `Infrastructure` split.
* Added production authentication hardening guidance covering provider configuration, HTTPS/proxy behavior, redirect and callback URLs, cookie security, claims translation, token handling, session behavior, and provider smoke testing.
* Added middleware ordering rationale and documented order-sensitive invariants for the centralized application pipeline.
* Added a template-owned `IApplicationAuditStore` seam for application audit records.
* Added `ProjectTemplate:DataAccess:Auditing:StorageMode` with `Local` as the built-in default and `Outbox` / `ExternalSink` as explicit extension-mode names.
* Added focused tests for default local audit store registration, audit storage mode configuration, custom audit store behavior, and sync no-op save behavior.

### Changed

* Routed synchronous and asynchronous audit record creation through the audit store seam while preserving local EF Core audit storage by default.
* Short-circuited `ApplicationDbContext.SaveChanges` and `SaveChangesAsync` when the EF Core change tracker has no pending changes.
* Refreshed configuration, data-access, public-surface, and example appsettings documentation to align with the audit storage configuration shape.
* Updated article index and documentation navigation coverage for newer guidance pages.
* Reformatted documentation image assets for consistent repository and documentation display.

### Notes

* This is a minor release because it adds optional extension points and documentation while preserving the stable `2.x` package identity, template short name, template options, and default scaffold behavior.
* Local audit storage remains the default. `Outbox` and `ExternalSink` modes require a consuming application to register a custom `IApplicationAuditStore` implementation.
* Existing consumers do not need to change configuration unless they intentionally adopt a non-local audit storage mode.

## 2.0.1 - 2026-06-26

### Changed

* Refreshed post-2.0 documentation to align README, DocFX navigation, package guidance, release guidance, support policy, maintainer guidance, security policy, telemetry notes, runtime readiness notes, and Docker documentation with the current `NetCoreApplicationTemplate` package identity.
* Replaced repository/package branding assets with an original NetCoreApplicationTemplate icon that better reflects the project as a secure, extensible ASP.NET Core application baseline.
* Updated documentation-site branding to use the new icon assets without disrupting DocFX navigation layout.
* Confirmed NuGet Trusted Publishing workflow permissions include the required GitHub Actions OIDC token permission for public package publication.

### Notes

* This is a patch release focused on documentation, package metadata, release-readiness cleanup, branding assets, and trusted-publishing readiness.
* No generated scaffold behavior, template short name, template options, or public package identity changes are included.

## 2.0.0 - 2026-06-25

### Breaking Changes

* Renamed the NuGet package from `CDCavell.NetCoreApplicationTemplate` to `NetCoreApplicationTemplate`.
* Consumers should update package installation commands and references to use the new package ID.

### Changed

* Updated the public NuGet package identity to the simplified project-centered name `NetCoreApplicationTemplate`.
* Updated package metadata to align with the new package ID.
* Updated release metadata for the `2.0.0` package line.
* Switched NuGet.org publication to **NuGet Trusted Publishing**, removing the need for a long-lived NuGet API key for public package publishing.
* Updated the package publishing workflow to use GitHub Actions OIDC authentication for NuGet.org publishing.

### Migration Notes

Replace package installation commands such as:

```powershell
dotnet new install CDCavell.NetCoreApplicationTemplate
```

with:

```powershell
dotnet new install NetCoreApplicationTemplate
```

If the old package is already installed locally, uninstall it first:

```powershell
dotnet new uninstall CDCavell.NetCoreApplicationTemplate
dotnet new install NetCoreApplicationTemplate
```

### Notes

The previous `CDCavell.NetCoreApplicationTemplate` package should be treated as the legacy package identity and deprecated on NuGet with alternate package guidance pointing to `NetCoreApplicationTemplate`.

This release does not change the project’s core purpose: providing a production-oriented ASP.NET Core application template with structured logging, security headers, forwarded headers, rate limiting, centralized error handling, authentication-ready architecture, and EF Core-ready structure.

## 1.0.4 - 2026-06-22

### Fixed

* Added `SQLitePCLRaw.bundle_e_sqlite3` package reference to replace deprecated SQLite bundle usage.
* Updated SQLite dependency path to use the supported bundled native SQLite provider.
* Resolved dependency warning related to deprecated SQLite library usage.

### Notes

* This is a dependency maintenance release.
* No application behavior, public APIs, or template structure were intentionally changed.

## 1.0.3 - 2026-06-15

### Changed

* Updated centrally managed NuGet package versions used by the template, tests, persistence layer, authentication integrations, observability support, configuration abstractions, logging configuration, and test dependencies.
* Updated Microsoft ASP.NET Core authentication and MVC testing packages from `10.0.8` to `10.0.9`.
* Updated Microsoft Entity Framework Core packages from `10.0.8` to `10.0.9`.
* Updated `Microsoft.Extensions.Configuration.Abstractions` from `10.0.8` to `10.0.9`.
* Updated OpenTelemetry hosting/exporter packages from `1.15.3` to `1.16.0`.
* Updated `Serilog.Settings.Configuration` from `10.0.0` to `10.0.1`.
* Updated `System.Drawing.Common` from `10.0.8` to `10.0.9`.

### Maintenance

* Keeps the stable `1.0.x` line current with dependency maintenance only.
* No template source code, generated scaffold structure, package identity, or documented runtime behavior changes are included in this patch release.

## 1.0.2 - 2026-06-09

### Changed

* Updated application and package metadata for the stable `1.0.x` line.
* Refreshed release documentation and package validation guidance.
* Updated README release references and template installation examples.

### Maintenance

* Prepared the repository for the `1.0.2` package release.
* No generated scaffold behavior changes are included in this release.
