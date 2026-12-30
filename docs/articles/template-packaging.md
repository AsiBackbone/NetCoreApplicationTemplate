# Template Packaging

This repository includes a `dotnet new` template scaffold and a NuGet template package project.

The scaffold can be installed locally from source for development, or packed into a `.nupkg` and installed through the same package-based flow expected for consumers.

Package-based validation is preferred because it verifies the actual distribution artifact instead of only the repository working tree.

## Template Identity

| Field | Value |
|:---|:---|
| Template short name | `netcoreapp-template` |
| Current NuGet package ID | `NetCoreApplicationTemplate` |
| Previous NuGet package ID | `CDCavell.NetCoreApplicationTemplate` |
| Template identity | `AsiBackbone.NetCoreApplicationTemplate.CSharp` |
| Template group identity | `AsiBackbone.NetCoreApplicationTemplate` |
| Source replacement token | `ProjectTemplate` |
| Current package version | `2.11.17` |

The version above and the pinned NuGet install command describe the latest **published stable release**, not necessarily an unpublished candidate prepared on `main`. The [documentation homepage](../index.md) links the reviewed release and its notes; `Directory.Build.props` identifies a locally built candidate. The post-publication release-update PR synchronizes the published references.

The `2.0.0` release moved the public NuGet package ID to `NetCoreApplicationTemplate`. Release `2.8.0` aligns the internal template identity and group identity with the `AsiBackbone` organization namespace. The public package ID and template short name remain unchanged.

## Discovery Metadata

The repository description and topics and the package `Description` and `PackageTags` in `eng/NetCoreApplicationTemplate.Template.csproj` are one discovery surface: GitHub search reads the first, NuGet search reads the second. They were reviewed together on 2026-11-03 for [AsiBackbone/NetCoreApplicationTemplate#679](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/679).

| Surface | Result |
|:---|:---|
| Repository description and topics | Retained. They already name the generated capabilities (`authentication`, `ef-core`, `security-headers`, `structured-logging`, `rate-limiting`, `secure-by-default`, and so on). Repository settings are maintained outside this repository. |
| Package `Description` | Retained. A free-text NuGet search for "authentication template", "authorization template", "security-headers", "structured-logging", or "ef-core template" already returned the package in the top 20. |
| Package `PackageTags` | Changed. The tags were `dotnet-new`, `templates`, `aspnetcore`, `mvc`, `web`, `enterprise`, and `security`. Tag-filtered searches such as `tags:security-headers` and `tags:authentication` didn't return the package, because none of the generated capabilities was a tag. |

The tags now add `authentication`, `authorization`, `ef-core`, `security-headers`, and `structured-logging`. Each one corresponds to behavior in the default scaffold: cookie authentication, the authenticated fallback authorization policy and named policies, EF Core data access, the security-header middleware, and Serilog request and application logging. The list deliberately isn't exhaustive: options such as `--dbProvider none` still exist, and terms like `rate-limiting` stay in the description and repository topics rather than growing the tag list further. The tags first ship in `2.11.8`; the published `2.11.7` package is unchanged.

`RepositoryLintTests.TemplatePackageTags_MatchReviewedDiscoveryVocabulary` pins the reviewed tag set, so adding, removing, or reordering a tag fails the test until this section and the test are updated together.

## Consumer Scaffold Boundaries

The scaffolded output intentionally includes:

- Source projects under `src/`.
- Baseline tests under `tests/`.
- Checked-in `packages.lock.json` files for every generated project.
- The shared AsiBackbone `.editorconfig` formatting and analyzer baseline.
- Docker support files.
- `LICENSE.txt`.
- `ASSETS-LICENSES.md`.
- A consumer-oriented `README.md` generated from `.template.content/README.md`.

The repository-level `ASSETS-LICENSES.md` inventories package, documentation, NuGet icon, and generated-application assets. Generated projects receive `.template.content/ASSETS-LICENSES.md`, which retains the applicable package and application-favicon notices without referring to repository-only `docs/images/` or `PACKAGE-ICON.png` paths. Update both inventories when generated dependencies change; update the repository inventory when repository or package image assets change.

The scaffolded output intentionally excludes repository-maintainer content such as:

- `.github/` workflow and issue-template files.
- `.template.config/` and `.template.content/` authoring files.
- DocFX documentation source and ADRs.
- Changelog, citation, community, governance, contribution, security, and release-management files.
- Repository maintenance scripts and pre-generated SQL migration scripts.
- Repository maintainer badges and release instructions.

The scaffold does not ship a pre-generated SQL migration script. SQL is provider-specific and a checked-in generated artifact can become stale as migrations evolve. Consumers should generate and review a script from the migrations in their generated application for the target provider and deployment state.

### Generated Formatting Baseline

The repository-root `.editorconfig` is the shared baseline ratified for `AsiBackbone/AsiBackbone`, `AsiBackbone/Learning`, and `AsiBackbone/NetCoreApplicationTemplate`. It is explicitly included by `.template.config/template.json`, packed into the template NuGet package, and required by the golden scaffold manifest. The scaffold validator verifies that the generated file matches the repository baseline exactly, including for all six supported authentication and database option combinations exercised by CI.

Generated applications receive this file as a consistent starting point and may customize it after generation to suit their own requirements. The baseline currently has no NetCoreApplicationTemplate-specific extensions. Any future repository-only exception must be clearly labeled, scoped to template-authoring paths that cannot match generated application content, and reviewed before the baseline is synchronized to sibling repositories.

## Template Content Overlay

`.template.content/` holds files that replace their `src/` counterparts during scaffolding. An overlay file shadows the repository file entirely, so a setting added to `src/ProjectTemplate.Web/appsettings.json` and not to the overlay is absent from every generated project. Nothing fails when that happens: the overlay is still valid JSON, and the missing key falls back to its code default, so the drift is only visible by comparing the two files.

`eng/Validate-TemplateContentOverlay.ps1` compares the JSON key structure of each overlay file against its `src` counterpart and fails when a key exists in one and not the other. Values are compared as well, except where the overlay holds a template token such as `TemplateAuthEnabled`, `TemplateDataProvider`, or `TemplateDataConnectionStringName`, since those are substituted during scaffolding and are expected to differ.

CI runs it on every build. Run it locally after changing either file:

```powershell
./eng/Validate-TemplateContentOverlay.ps1
```

Overlay files with no `src` counterpart, such as `nuget.config` and `README.md`, are scaffold-specific by design and are skipped.

## Golden Scaffold Manifest

The approved default scaffold surface is tracked in `eng/scaffold-manifest.default.json`.

The manifest is validated by `eng/Validate-ScaffoldManifest.ps1` after CI packs the template package, installs the generated `.nupkg`, and scaffolds the default `ContosoSecurityPortal` project.

The manifest check fails when:

- An expected consumer file is missing.
- An expected consumer directory is missing.
- An unexpected root-level file is generated.
- The generated `.editorconfig` differs from the shared repository baseline.
- Generated `Directory.Build.props` includes repository validation or template packaging properties. Keep the XML template condition around those properties in the repository file so MSBuild can read them here and the template engine omits them from consumer projects.
- A maintainer-only path such as `.github/`, `.template.config/`, `.template.content/`, `docs/`, `eng/`, `examples/`, `scripts/`, `CHANGELOG.md`, `CITATION.cff`, `CONTRIBUTING.md`, `RELEASE.md`, or `SECURITY.md` appears in the scaffolded output.
- The generated consumer README contains repository maintainer content such as workflow badges or the current-release block.

The manifest intentionally allows recursive content under `src/` and `tests/` because those folders are part of the consumer scaffold surface. Root-level additions should be added to `expectedFiles` only when they are intended public scaffold files.

### Validate a Generated Scaffold Locally

After packing and installing the template package, generate the default scaffold:

```powershell
dotnet new netcoreapp-template -n ContosoSecurityPortal --output ./artifacts/scaffold/ContosoSecurityPortal
```

Validate the scaffold against the checked-in manifest:

```powershell
./eng/Validate-ScaffoldManifest.ps1 -ScaffoldRoot ./artifacts/scaffold/ContosoSecurityPortal
```

### Intentionally Update the Manifest

When the public scaffold surface intentionally changes, regenerate the scaffold from the packed `.nupkg`, inspect the generated output, and then refresh the manifest:

```powershell
./eng/Validate-ScaffoldManifest.ps1 -ScaffoldRoot ./artifacts/scaffold/ContosoSecurityPortal -Generate
```

Review the manifest diff carefully before committing. Changes to root-level files, maintainer-only exclusions, template source boundaries, README content checks, or public scaffold folders should be treated as release-surface changes.

## Pack the Template Package

From the repository root:

```powershell
dotnet pack ./eng/NetCoreApplicationTemplate.Template.csproj --configuration Release --output ./artifacts/template-package
```

Tagged releases generate an SPDX SBOM and a SHA-256 manifest from this exact `.nupkg`, publish GitHub build-provenance attestations, sign the `.nupkg` with a Cosign keyless blob signature, and attach the package, its `*.sigstore.json` bundle, and the durable evidence to the corresponding GitHub Release. NuGet Trusted Publishing authenticates the protected workflow to NuGet.org but does not sign the package. The Sigstore bundle covers only the GitHub Release copy; NuGet.org serves a repository-signed copy with a different digest. Verify that copy with `dotnet nuget verify --all <package-path>`. NuGet author signing is not required under [ADR-0006](../adr/0006-adopt-organization-release-signing-policy.md); the OCI image's Cosign signature is a separate control and does not cover the `.nupkg`.

See [Container Release Publishing](container-publish.md#durable-release-assets) for the release asset contract and tested consumer verification commands.

### Signature verification and signature requirements

.NET 11 verifies a signed template package downloaded from a configured or additional NuGet source when platform verification is enabled. Verification and requiring a signature are separate policies:

- `signatureValidationMode=accept` (the default) verifies a package that is signed but permits an unsigned package when the source does not require repository signing.
- `signatureValidationMode=require` rejects an unsigned package and requires the signature to match a configured trusted signer.
- A local `.nupkg` path install is outside the source-download verification behavior. Release validation therefore places the candidate in an isolated local feed and installs it by exact package ID and version.
- Windows always enables verification. Linux enables it by default. macOS requires `DOTNET_NUGET_SIGNATURE_VERIFICATION=true` when verification evidence is required. Do not set the variable to `false` to work around a verification failure.

Private-feed operators must define their own source, package-source mapping, `signatureValidationMode`, and trusted author/repository signers in the applicable `nuget.config`. NCAT's current locally built package is unsigned, and the package NuGet.org serves has a NuGet.org repository signature rather than an NCAT author signature. The detached Sigstore bundle verifies only the byte-identical GitHub Release package and is not evaluated by `dotnet new install`.

The release gate runs `eng/Test-TemplatePackageSignaturePolicy.ps1` against signed, unsigned, tampered, and untrusted-policy cases without disabling verification. It runs `eng/Test-CleanTemplatePackageConsumer.ps1` first against the exact candidate package in a clean SDK/template/NuGet cache; then, in the release workflow, against the exact signed package downloaded from the GitHub Release before the NuGet push, and finally, after publication, against the exact package ID and version served by NuGet.org. Every run generates all combinations in `eng/template-option-matrix.json`, then performs locked restore, Release build, and Microsoft.Testing.Platform tests.

## Install the Template Package

Install the published package from NuGet:

```powershell
dotnet new install NetCoreApplicationTemplate::2.11.17
```

Install a locally packed package:

```powershell
dotnet new install ./artifacts/template-package/NetCoreApplicationTemplate.2.11.17.nupkg
```

## Create a New Project from the Template

From a separate working directory:

```powershell
dotnet new netcoreapp-template -n ContosoSecurityPortal
```

Use a project name that is also a valid C# identifier, such as `ContosoSecurityPortal`. Dotted project names require additional template symbol handling so namespace replacement and type-name replacement can be handled separately.

This creates a new project using `ContosoSecurityPortal` as the replacement name for the source template namespace and project prefix.

## Template Options

The template intentionally exposes a small set of stable options for common scaffold variants.

| Option | Default | Supported values | Description |
|:---|:---|:---|:---|
| `--authProvider` | `cookie` | `cookie`, `none` | Selects the generated authentication baseline. Use `cookie` for the default cookie-authentication-ready baseline or `none` to generate the application with application authentication disabled by default. |
| `--dbProvider` | `sqlite` | `sqlite`, `sqlserver`, `none` | Selects the generated data access mode. Use `sqlite` for the default local development configuration, `sqlserver` for the SQL Server provider configuration, or `none` to generate the application with EF Core data access disabled. |
| `--skipRestore` | `false` | `true`, `false` | Skips the post-create NuGet restore action when set to `true`. |

Example non-default scaffold:

```powershell
dotnet new netcoreapp-template `
  --name ContosoNoAuthSqlServer `
  --authProvider none `
  --dbProvider sqlserver
```

All supported variants preserve the template's core infrastructure guardrails, including structured logging, centralized error handling, health checks, security headers, rate limiting, and safe defaults.

### Authentication-disabled variant

The `--authProvider none` option generates the application with `ProjectTemplate:Authentication:Enabled` and `ProjectTemplate:Authentication:Cookie:Enabled` set to `false`.

The application still includes the authentication and authorization infrastructure so consumers can enable or replace authentication later. Test cases that intentionally exercise protected endpoints may enable test authentication through in-memory test configuration.

### SQL Server variant

The `--dbProvider sqlserver` option excludes the SQLite-specific `Data/Migrations` history and migration tests from generated output. Consumers must create provider-compatible SQL Server migrations before running `dotnet ef database update`.

To keep this omission operationally visible, a generated SQL Server scaffold emits a startup warning when no EF Core migrations are present. The warning explains that the SQLite history was intentionally omitted and provides the exact `dotnet ef migrations add InitialSqlServer ...` command. In the NCAT 2.x line this is advisory: startup continues, and migrations are never generated or applied automatically.

### Data-access-disabled variant

The `--dbProvider none` option generates the application with `ProjectTemplate:DataAccess:Provider` set to `None`.

When data access is disabled, EF Core application data access services are not registered, including `ApplicationDbContext`, `IDbContextFactory<ApplicationDbContext>`, and EF-backed services that require `ApplicationDbContext`.

This mode is appropriate for lightweight applications, workers, external modules, or services that use a separate persistence strategy.

## Restore, Build, and Test the Generated Project

```powershell
cd ContosoSecurityPortal
dotnet restore ContosoSecurityPortal.slnx --locked-mode
dotnet build ContosoSecurityPortal.slnx --configuration Release --no-restore
dotnet test --solution ContosoSecurityPortal.slnx --configuration Release --no-build --no-restore
```

The generated `global.json` explicitly selects Microsoft.Testing.Platform, and the generated test project references `xunit.v3`. This keeps the test runner posture deterministic across local development and CI rather than relying on SDK inference. The release smoke test uses the actual MTP solution syntax, `dotnet test --solution <name>.slnx`.

Every generated project includes a checked-in `packages.lock.json`. Use `--locked-mode` in CI and other repeatable builds so restore fails when declared dependencies and the recorded graph differ. After an intentional dependency change, run `dotnet restore --force-evaluate`, review the resulting lock-file changes, and commit them with the package update.

The generated `nuget.config` restores only from nuget.org and maps every package ID to it with package source mapping. To add a private feed, add both the source and a mapping for its package IDs; see [Package Source Mapping](build-quality.md#package-source-mapping).

## Update the Installed Template

Install the newer package version:

```powershell
dotnet new install NetCoreApplicationTemplate
```

The .NET SDK updates the installed template package when the package identity matches and the new package version is higher.

This updates only the template used for *new* projects. It does not change applications you already generated. To bring template changes into an existing application, see [Upgrade a Generated Application](upgrade-generated-application.md).

## Compare Two Template Versions

`eng/Compare-TemplateVersions.ps1` shows maintainers what changes in a generated application between two package versions. It needs a checkout of this repository, PowerShell 7.4 or later, Git, and the .NET SDK selected by `global.json`. Consumers without a checkout can follow the [two-directory comparison](baseline-branch.md#two-directory-comparison).

Compare two published versions:

```powershell
./eng/Compare-TemplateVersions.ps1 -Original 2.11.15 -Candidate 2.11.17
```

Compare a published version with a [locally packed](#pack-the-template-package) candidate, using other options, and also write a patch:

```powershell
$candidate = (Get-ChildItem ./artifacts/template-package/*.nupkg).FullName
./eng/Compare-TemplateVersions.ps1 `
  -Original 2.11.17 `
  -Candidate $candidate `
  -Name ContosoPortal `
  -AuthProvider none `
  -DbProvider sqlserver `
  -OutputRoot ./artifacts/template-comparison/2.11.17-to-candidate `
  -Patch
```

`-Original` and `-Candidate` each take an exact version or the path of a `.nupkg` file. Versions are downloaded from NuGet.org and their signatures verified. Local files are not signature-checked. The defaults are `ContosoSecurityPortal`, `cookie`, and `sqlite`, and only combinations in the [option matrix](template-option-matrix.md) are accepted.

| Output | Contents |
|:---|:---|
| `report.md` | Package hashes, inputs, every added, deleted, and edited file, and the dependency and configuration values that changed |
| `template.patch` | With `-Patch`, a Git patch from the original scaffold to the candidate; empty when they are identical |

Results go to a new directory under `artifacts/template-comparison/` unless you set `-OutputRoot`. Existing results are never overwritten.

Exit code 0 means the comparison completed, whether or not the versions differ. Any failure returns a nonzero exit code and writes no report. The script stops when:

- the name or options are not supported, or a package cannot be found, verified, or identified;
- generation fails, or the output does not match the selected options;
- two runs of the same package with the same inputs differ; or
- a candidate with this checkout's version does not match the [scaffold manifest](#golden-scaffold-manifest). The manifest check applies only to the default name.

The script generates everything in a temporary directory with its own template hives and Git repository, then deletes it. It does not change your installed templates, your working tree, or an existing application. The patch is for review: it describes a pristine scaffold, so apply it to an application only through the [upgrade guide](upgrade-generated-application.md).

`eng/Test-TemplateVersionComparison.ps1` tests the script with packages derived from a locally packed template. CI runs it on Linux and Windows.

## Test an Upgrade With Local Customizations

`eng/Test-TemplateUpgrade.ps1` checks that a customized application survives an upgrade to the template in this checkout. CI runs it on Linux and Windows. To run it locally, install the .NET SDKs that both template versions select: 10.0.4xx for 2.11.17 and the version in `global.json` for the candidate.

```powershell
./eng/Test-TemplateUpgrade.ps1
```

The script packs the template, or uses a package matching this checkout's version supplied with `-PackagePath`. It uses the application name from the [scaffold manifest](#golden-scaffold-manifest) so the comparison validates the candidate. A skipped manifest check fails the test. It then works in a temporary directory:

1. It downloads the original package, 2.11.17, and checks its signature and pinned content hash.
2. It generates a cookie/SQLite application and adds a custom library, a project reference, a package dependency, an application version, and an edited Razor page. The result must pass locked restore, Release build, and tests.
3. It applies the patch from `eng/Compare-TemplateVersions.ps1` in a separate worktree, following the [upgrade guide](upgrade-generated-application.md).
4. It checks all five customizations, rejects maintainer packaging properties in the upgraded `Directory.Build.props`, and compares the set of customized files against the candidate. Regenerated lock files must keep the application's internal version ranges and its own package, and locked restore must leave them unchanged. The Release build and tests must pass.

Only conflicts with a fixed rule are resolved automatically: the application keeps its version in `Directory.Build.props`, and lock files are regenerated. Any other conflict stops the upgrade.

These negative cases confirm that the checks work:

- **Stale lock file.** After a central version changes, locked restore fails with `NU1004` and does not rewrite the lock files. After the application version changes, regenerating the lock files shows the difference. See [Reconcile Dependencies and Lock Files](dependency-reconciliation.md#what-locked-restore-does-not-catch).
- **Dropped project reference.** The lost customization is reported and the Release build fails. Locked restore still succeeds, so it cannot be relied on to detect a missing project reference.
- **Conflicting page edit.** The upgrade stops, names the page, and leaves it unchanged.

Results go to a new directory under `artifacts/template-upgrade/` unless you set `-OutputRoot`. `upgrade-report.md` lists the versions, SDKs, conflicts, and checks, and is also written when the test fails. The `delta` directory holds the comparison report and patch. CI uploads both as an artifact.

No 3.x package has been published, so the test crosses a major version. The report labels each step that an ordinary upgrade does not need as **Cross-major**, and says which steps the test does not exercise. It does not build the container image or migrate existing data. When a 3.x package is published, update the version and content hash at the top of the script and the .NET 10 SDK in the CI job.

## Uninstall the Template

```powershell
dotnet new uninstall NetCoreApplicationTemplate
```

## Local Repository Install

For local authoring and quick iteration, the template can still be installed from the repository root.

On Windows:

```powershell
dotnet new install .\
```

On Linux or macOS:

```bash
dotnet new install ./
```

Then generate from a separate working directory:

```powershell
dotnet new netcoreapp-template -n ContosoSecurityPortal
```

Local repository install is useful during template development, but package-based install should remain the primary validation path before release.

## CI Smoke Test

The CI workflow packs the template package, installs the generated `.nupkg`, scaffolds a new project with `dotnet new netcoreapp-template`, validates the scaffolded output and its required lock files against the golden manifest, restores in locked mode, builds the generated output, runs generated tests, and uninstalls the template package. It also adds the [public feature tutorial](public-feature-tutorial.md#how-this-tutorial-is-tested) to a separate generated application and runs its access tests.

The smoke test runs on Linux and Windows for pull requests. Release tags add macOS, and package publication waits for
that release-only check so path handling and package installation are validated across all supported runner
environments without consuming limited macOS runner capacity on every pull request.

On Linux runners, CI also validates the Docker consumer path from the generated scaffolded output. The Docker restore layer copies each required project lock file before running `dotnet restore --locked-mode`. This Docker smoke test builds the generated Docker image, validates `docker compose config`, starts the generated Compose application, verifies `/health/live`, captures Compose logs for diagnostics, and tears down the Compose stack during cleanup.

Docker runtime validation is intentionally limited to Linux runners. The goal is to prove that Docker files emitted by the template are usable by a generated consumer project, not to certify Docker host behavior across every operating system.

## Distribution Direction

The stable distribution model is a published NuGet template package installable with `dotnet new install`.

Stable usage follows this pattern:

```powershell
dotnet new install NetCoreApplicationTemplate
dotnet new netcoreapp-template -n ContosoSecurityPortal
```
