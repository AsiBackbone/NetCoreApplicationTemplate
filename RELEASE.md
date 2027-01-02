# Release Checklist and Runbook

Use this checklist before publishing a stable NetCoreApplicationTemplate package, GitHub Release, documentation update, Zenodo archive, or related release artifact.

This runbook is intentionally version-neutral. The current stable NuGet package identity is `NetCoreApplicationTemplate`; `CDCavell.NetCoreApplicationTemplate` is the legacy 1.0 package identity.

## 1. Release Branch Preparation

1. Confirm `main` is green in CI before creating the release branch.
2. Create a release branch from the current `main` head.
3. Confirm all planned release-readiness issues are merged before opening the release PR.
4. Avoid feature work on the release branch unless it directly addresses release validation, documentation, packaging, or blocking defects.
5. Treat the release branch as a short-lived preparation branch rather than a publishing boundary. Merge the completed release PR into protected `main` before creating any production `v*.*.*` tag.
6. Use a release-candidate tag, dry-run workflow, or pre-release GitHub Release before creating a DOI-bearing stable release when release automation, NuGet publication, Zenodo metadata, signing, SBOM generation, container publication, or documentation publication has changed since the previous release.
7. Do not retain the release branch after its pull request merges. The repository automatically deletes eligible merged head branches; if automatic deletion does not apply, delete the branch manually after confirming the merge is present on `main`.
8. Preserve release identity with the immutable `vMAJOR.MINOR.PATCH` tag, published GitHub Release, artifacts, and merged `main` commit. Never retain a merged release branch as the sole release record.

Example:

```powershell
git checkout main
git pull
git checkout -b release/vMAJOR.MINOR.PATCH
```

## 2. Release Gate Validation

Complete these checks before tagging a stable release:

- Run `./scripts/Test-RepositorySecurityControls.ps1 -FailOnUnavailable` with a repository-administrator `gh` login and confirm it passes. The audit is read-only and verifies secret scanning, push protection, the `main` ruleset and its required checks, and the no-reviewer state of `template-package-publish` against [`eng/repository-controls`](eng/repository-controls/README.md).
- Complete the manual items in the [Repository Security Profile](docs/articles/repository-security-profile.md#verification-checklist) verification checklist.
- Confirm the production release tag will point to the current protected `main` tip after the release pull request is merged. The stable-release workflow enforces this provenance before preflight.
- Confirm CI passes on the release branch.
- Confirm CodeQL/security scanning passes.
- Confirm dependency/audit scanning has no unresolved release-blocking findings.
- Confirm the stable-release container preflight builds and scans the exact retained image archive before the protected
  NuGet publication job can start, and fails on every HIGH or CRITICAL finding.
- Run `./scripts/Validate-VersionConsistency.ps1`.
- Confirm the version in `Directory.Build.props`, `eng/NetCoreApplicationTemplate.Template.csproj`, `CITATION.cff`, README examples, package documentation, and the latest `CHANGELOG.md` heading is aligned.
- Confirm tag/version agreement checks are part of the release gate.
- Run the release build quality commands documented in `docs/articles/build-quality.md`.
- Confirm `CI` passed for the exact intended release commit with `egress_policy: block`, including the Linux x64 and Windows smoke jobs, before creating the immutable stable tag, and record the run URL with the release evidence. A full-platform manual run is not required, because GitHub-hosted macOS capacity is limited. The macOS smoke job runs once, on the release tag, and must pass before NuGet publication. Native Linux ARM64 is not part of the release gate.
- Confirm the `Clean template package consumer` check installed the exact candidate by package ID/version from an isolated feed and passed all six option combinations through locked restore, Release build, and `dotnet test --solution <name>.slnx` under Microsoft.Testing.Platform.
- Confirm the .NET 11 signature-policy evidence covers a valid repository-signed package, unsigned candidate behavior under both `accept` and `require`, tampered signed-package rejection, and rejection when the signer is outside the configured trust policy. Do not disable verification to make a case pass.
- Confirm scaffolded output matches `eng/scaffold-manifest.default.json`.
- Confirm scaffolded output contains no maintainer-only files.
- Confirm the template package ID remains `NetCoreApplicationTemplate` unless the release is intentionally changing package identity.
- Run `./eng/Validate-Dco.ps1` and confirm every non-exempt commit after the recorded enforcement boundary has a matching DCO sign-off.
- For user-interface or documentation-presentation changes, record keyboard-only, screen-reader, contrast, zoom/reflow, and forced-colors validation under [ACCESSIBILITY.md](ACCESSIBILITY.md), including any known limitations or tracking issues.

## 3. Artifact Confirmation

Before approving publication, review generated artifacts from the release workflow:

- `.nupkg`
- `.nupkg.sigstore.json` Cosign keyless signature bundle for the exact `.nupkg`
- `.snupkg`, if produced
- Container image digest, if containers are published
- Package and container SPDX SBOMs
- Package and container provenance attestations
- Package and component SHA-256 hashes
- Package metadata
- Generated release notes
- Unified `release-evidence-manifest.json`
- Generated documentation artifacts
- DOI / Zenodo archive record, when available

Confirm artifact names, versions, repository URLs, license metadata, authorship metadata, package descriptions, package IDs, and release notes are accurate before publication.

For a tagged release, confirm the GitHub Release contains all nine durable release assets documented in [Container Release Publishing](docs/articles/container-publish.md#durable-release-assets). GitHub Actions artifacts are temporary workflow hand-offs and do not satisfy this requirement.

## 4. NuGet Publication Policy

The current public package identity is:

```text
NetCoreApplicationTemplate
```

The previous package identity is legacy:

```text
CDCavell.NetCoreApplicationTemplate
```

Current NuGet.org publication uses NuGet Trusted Publishing through GitHub Actions OIDC. Avoid introducing long-lived NuGet API keys for normal NuGet.org publication unless the publishing model changes and the security policy is updated.

Recommended order:

1. Confirm NuGet Trusted Publishing is configured for the current package identity.
2. Confirm the stable-release container preflight succeeds and retains the exact scanned image and evidence artifacts.
3. Confirm the `template-package-publish` GitHub environment exists without required reviewers or a wait timer. The
   environment remains attached to the publish job for NuGet Trusted Publishing identity.
4. Run the `Publish Template Package` workflow manually to confirm packing and artifact generation. Manual dispatch is
   always pack-only and cannot publish a package.
5. Review generated `.nupkg` metadata before publishing to NuGet.org.
6. Create the release tag only when the candidate is ready for automatic publication after preflight.
7. Confirm the published NuGet package page, README, package icon, package version, package ID, repository URL, license, authorship metadata, and tags render correctly.

## 5. Package Signing Policy Confirmation

Package signing follows [ADR-0006](docs/adr/0006-adopt-organization-release-signing-policy.md), which adopts the organization [release artifact signing and supply-chain trust policy](https://github.com/AsiBackbone/.github/blob/main/assurance/SIGSTORE.md). NuGet author signing is not required. ADR-0006 supersedes the [ADR-0005](docs/adr/0005-defer-nuget-package-signing.md) deferral, so there is no deferral date to check.

Before publication, confirm:

- No [reconsideration trigger](docs/adr/0006-adopt-organization-release-signing-policy.md#reconsideration-triggers) in ADR-0006 has occurred. If one has, stop and record a new decision before publishing.
- The existing release gates still apply unchanged: the `.nupkg` Sigstore bundle and the OCI digest signature verify against their pinned release-tag identities, with negative tests, and the durable evidence assets are complete. Release-line gates, such as the 3.0.0 gates in [#746](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/746) and [#748](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/748), stay open until they actually pass.

Before the package is signed or attached to a GitHub Release, the same workflow's `validate-release-package` job installs the exact `.nupkg` in a clean environment and exercises all six scaffold combinations. CI tests a separately packed candidate, so this is the only pre-publication check of the released bytes. The job has no publication permissions, and the publish job accepts only files that match the checksums recorded when the package was packed. A failure stops the run before anything is published. Its result is in the `github-release-template-consumer-evidence` artifact, whose `installedPackageSha256` must equal `package.packageSha256` in `template-package-manifest.json`.

After NuGet.org publication, the package NuGet.org serves must be verified. It is repository-signed and has a different digest from the GitHub Release package, so neither the Sigstore bundle nor `packageSha256` applies to it. On this release line the protected `publish-template-package.yml` workflow does this automatically ([#746](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/746)): its `Download and verify the NuGet-served package` step downloads the published package from NuGet.org and runs `dotnet nuget verify --all`, a failure blocks the dependent container job and follows the incident path below, and the separate `validate-published-package` job installs that package in a clean environment and exercises all six scaffold combinations. Its `published-nuget-template-consumer-evidence` artifact is temporary, so record the workflow run, SDK version, and result with the release.

To re-check a published package by hand:

```powershell
$version = '<version>'
Invoke-WebRequest "https://www.nuget.org/api/v2/package/NetCoreApplicationTemplate/$version" -OutFile "./NetCoreApplicationTemplate.$version.nupkg"
dotnet --version
dotnet nuget verify --all "./NetCoreApplicationTemplate.$version.nupkg"
```

Record the SDK version, platform, and result with any manual check. Do not describe the NuGet.org copy of a release as verified unless that release's check ran and passed.

External contributors are not expected to sign release packages. Official packages should be produced only by the maintainer-controlled release workflow.

Do not conflate controls: NuGet Trusted Publishing authenticates publication; the NuGet.org repository signature covers only the bytes NuGet.org serves and identifies the registry, not NCAT; a Cosign keyless blob signature covers only the exact `.nupkg` attached to the GitHub Release, not the repository-signed copy NuGet.org serves; a separate Cosign signature covers only the OCI image digest; and SBOMs, hashes, Source Link, tags, and GitHub provenance attestations provide separate evidence. None is a NuGet author signature.

Publish tagged releases only through `Publish Stable Release`. The package and image signatures are verified against the reusable workflow identity at the release tag with the `push` trigger, so a tag publication started any other way fails before NuGet publication.

## 6. GitHub Release, Zenodo, and Documentation Validation

After creating the release candidate or stable release:

1. Confirm the GitHub Release points to the expected tag.
2. Confirm all nine durable release assets are present and versioned correctly, and verify the hashes recorded in `release-evidence-manifest.json`.
3. Confirm Zenodo receives the intended release only after integration is enabled.
4. Confirm Zenodo metadata matches `CITATION.cff` and `.zenodo.json`.
5. Confirm the DocFX documentation workflow completes.
6. Confirm the published GitHub Pages documentation loads successfully.
7. Confirm release badges and documentation links in README resolve correctly.
8. Confirm installation instructions use the current package identity.
9. Confirm the production deployment checklist is current.
10. Confirm release notes link to the production deployment checklist, package page, documentation site, and DOI/archive record when available.
11. Confirm the merged release branch is absent from the remote branch list. If a legacy release branch remains, verify its immutable tag and published GitHub Release before deleting it.
12. Confirm the exact `.nupkg` downloaded from the GitHub Release satisfies the package-manifest hash, its GitHub attestation verifies, and its `.sigstore.json` bundle verifies with the `templatePackageSignature.verificationCommand` recorded in `release-evidence-manifest.json`. Confirm the protected package workflow also passed its clean six-option consumer matrix on that exact package before the NuGet push.
13. Confirm the OCI digest satisfies both the Cosign signature and GitHub provenance verification commands recorded in `container-image-manifest.json`.
14. Review the OpenSSF Scorecard Signed-Releases result after publication. Treat it as a discoverability signal, not as proof that a signature is valid.
15. Confirm the protected package workflow downloaded the exact package ID/version from NuGet.org, passed `dotnet nuget verify --all` on the repository-signed bytes, and passed the clean six-option consumer matrix. Do not compare its hash to the GitHub Release `.nupkg`: NuGet.org repository signing intentionally changes the bytes.

## 7. Clean-Environment Post-Release Validation

After package publication, validate the published package from a clean environment rather than relying only on the repository workspace.

The protected package workflow performs the authoritative post-publication smoke test with an isolated .NET CLI home, template hive, NuGet cache, exact package version, all six option combinations, and the generated `.slnx` solution. For a manual reproduction of one default scaffold:

```powershell
mkdir C:\Temp\NetCoreApplicationTemplate-smoke
cd C:\Temp\NetCoreApplicationTemplate-smoke

dotnet new uninstall NetCoreApplicationTemplate
dotnet new install NetCoreApplicationTemplate@VERSION

dotnet new netcoreapp-template -n SmokeTestApp
cd SmokeTestApp

dotnet restore SmokeTestApp.slnx --locked-mode
dotnet build SmokeTestApp.slnx --configuration Release --no-restore
dotnet test --solution SmokeTestApp.slnx --configuration Release --no-build --no-restore
```

Then confirm:

- The generated solution builds cleanly.
- Tests pass.
- No maintainer-only files are scaffolded.
- README/package usage instructions match the published package behavior.
- The generated app can be started locally using documented instructions.

### Post-publication failure and recovery

NuGet publication is immutable and happens before the NuGet-served consumer check. If signature verification, package identity, restore, build, tests, or onboarding fails after publication:

1. The package workflow must fail, which prevents the dependent container publication and release-complete job from succeeding.
2. Do not delete or replace the tag, GitHub Release package, Sigstore bundle, provenance, SBOM, hashes, scan results, or other evidence. Preserve the failed run and package bytes for incident analysis.
3. Open or update a release-blocking incident, record the exact package ID/version, commit, workflow run, failing option and diagnostics, and assess whether the published NuGet version should be deprecated with a warning.
4. Do not repush the same version or bypass signature verification. Correct the defect on a new version, rerun every pre-publication gate, obtain maintainer approval, and publish through the protected stable-release workflow.
5. If container or documentation publication partially occurred, stop further promotion and record each affected surface. Resume only with an explicit recovery decision tied to the incident.

## 8. Visual Studio Template Validation

After package publication, validate that the template also works through Visual Studio's Create a new project experience.

Minimum Visual Studio smoke test:

1. Install the published package using `dotnet new install NetCoreApplicationTemplate`.
2. Restart Visual Studio.
3. Create a new project from `.NET Core Application Template`.
4. Validate at least the following option combinations:
   - `authProvider = cookie`, `dbProvider = sqlite`
   - `authProvider = cookie`, `dbProvider = sqlserver`
   - `authProvider = none`, `dbProvider = none`
5. Confirm the generated solution loads all expected projects.
6. Confirm restore and build succeed from Visual Studio.
7. Confirm the generated solution can also build from the command line.

For generated solutions, confirm project references resolve correctly and no generated project references a project that Visual Studio failed to load.

## 9. Container Smoke Validation

If containers are published for the release, validate them after publication:

- Confirm image tags match the release version.
- Confirm image digest/checksum information is available where applicable.
- Pull the published image from a clean environment.
- Start the container using documented configuration.
- Confirm the health endpoint or root smoke check responds as expected.
- Confirm logs do not expose secrets or release-only sensitive values.

Skip this section only when no container image is published for the release.

## 10. Rollback and Hotfix Guidance

Stable public artifacts should not be overwritten after publication.

Use this guidance for critical post-release issues:

- If the release fails before public publication, fix the workflow or release branch and rerun validation.
- If the GitHub Release is created but no downstream public artifact has been published, correct the release or recreate the tag only if it will not confuse consumers.
- If a NuGet package is published with incorrect metadata or behavior, publish a corrected patch version.
- If Zenodo metadata is incorrect before a DOI-bearing stable release, correct repository metadata before creating the stable release.
- If Zenodo has already archived the stable release, prefer a follow-up corrective release rather than rewriting history.
- If documentation is incorrect but package artifacts are valid, patch the documentation and note the correction in the next release notes when appropriate.
- If a security issue is discovered after release, create a hotfix branch from the release tag, apply the minimum safe fix, run the full release gate, and publish a patch release.

## 11. Zenodo Archival Sequence

Zenodo archives GitHub releases created after the GitHub integration is enabled.

Recommended order:

1. Confirm the GitHub repository is enabled in Zenodo.
2. Confirm `CITATION.cff` and `.zenodo.json` metadata are current.
3. Create a dry-run release tag when release metadata has changed materially.
4. Review the generated Zenodo DOI record and metadata.
5. Correct `CITATION.cff` or `.zenodo.json` if the DOI record is incomplete or misleading.
6. Create the stable release only after DOI metadata is acceptable.
7. Add or update the Zenodo DOI badge and citation block after the DOI/archive record is available.

## 12. Version Source of Truth

Before publishing a stable release, confirm every public version marker agrees with the intended release version.

| Surface | Source / location | Expected behavior |
|---|---|---|
| Assembly/package version | `Directory.Build.props` | `VersionPrefix`, `AssemblyVersion`, and `FileVersion` match the release version. |
| Latest published template package | `Directory.Build.props` | `PublishedTemplatePackageVersion` matches the README current-release marker and the latest package confirmed on NuGet.org; it remains behind an unpublished candidate and advances with post-publication markers. |
| Template package metadata | `eng/NetCoreApplicationTemplate.Template.csproj` | Package metadata resolves to the same version as the release tag. |
| Git tag | GitHub release tag | Stable releases use `vMAJOR.MINOR.PATCH`. |
| NuGet package | Published `.nupkg` metadata | Package version matches the Git tag without the leading `v`. |
| Container image | Published image tags | Version tag matches the Git tag without the leading `v`; digest is recorded. |
| Changelog | `CHANGELOG.md` | Latest heading matches the release version and date. |
| Citation metadata | `CITATION.cff` and `.zenodo.json` | Metadata reflects the stable release and DOI/archive expectations. |
| GitHub Release | Release title/body/assets | Release notes, attached assets, and links match the release tag. |
| Documentation | README and DocFX pages | Install commands, badges, release links, package identity, and citation guidance match the published release. |

## 13. Changelog and Release Note Process

Before creating a stable release:

1. Add a new `CHANGELOG.md` section above the previous release.
2. While the release is a candidate, use `## MAJOR.MINOR.PATCH - Unreleased`. Immediately before creating the stable tag, replace `Unreleased` with the actual publication date using `## MAJOR.MINOR.PATCH - YYYY-MM-DD`.
3. Group entries under headings such as `Added`, `Changed`, `Fixed`, and `Security`.
4. Confirm the changelog includes user-facing package, container, documentation, metadata, and security-governance changes.
5. Use the changelog section as the starting point for GitHub Release notes.
6. Add links from the GitHub Release notes to the production deployment checklist, package page, documentation site, and DOI/archive record when available.
7. Do not describe unpublished artifacts as available until they have been validated after publication.
8. Remove the candidate-status notice from the dedicated release notes before creating the stable tag. Tag-aware version validation rejects both that notice and an `Unreleased` changelog heading.
9. Run `Version Consistency` with `workflow_dispatch` on the exact candidate branch and set `release-tag` to the intended stable tag. Do not create the tag until this pre-tag finalization check passes.

## 14. Maintainer Review Points

Review before NuGet publication:

- Package ID is correct.
- Version is correct.
- README/package README render correctly.
- Repository URL, license, authorship, tags, and description are correct.
- The `.nupkg` installs successfully in a clean environment.
- No maintainer-only files are included in scaffolded output.

Review before container publication:

- Image tags are correct.
- Image digest is captured.
- The complete durable SBOM, provenance, digest, checksum, scan, notes, and manifest set is attached and anonymously retrievable.
- Vulnerability scan results are reviewed.
- Runtime smoke test passes.
- Logs do not expose secrets or release-only sensitive values.
