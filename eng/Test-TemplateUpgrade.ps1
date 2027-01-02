#requires -Version 7.4
<#
.SYNOPSIS
Tests that a customized application survives an upgrade from a published template package to a locally packed one.

.DESCRIPTION
Generates a cookie/SQLite application from a pinned, published package and adds five customizations: a custom library,
a project reference, a package dependency, an application version and an edited Razor page. It then applies the patch
from eng/Compare-TemplateVersions.ps1, as docs/articles/upgrade-generated-application.md describes, and checks that
every customization is still there and that the application restores, builds and passes its tests.

Negative cases follow: a stale lock file and a dropped project reference must be detected, and a conflict in the edited
page must stop the upgrade and leave the page as it was.

Everything happens in a temporary directory, which is deleted afterwards. The only output is the report directory. The
report is also written when the test fails.

The .NET SDKs selected by the global.json files of both template versions must be installed.

.PARAMETER PackagePath
The candidate package. The template is packed from this checkout when it is omitted.

.PARAMETER OutputRoot
Directory for upgrade-report.md and the reviewed delta (delta/report.md and delta/template.patch). It must not contain
an earlier result. The default is a new directory under artifacts/template-upgrade, which Git ignores.

.EXAMPLE
./eng/Test-TemplateUpgrade.ps1
#>
[CmdletBinding()]
param(
    [string]$PackagePath,

    [string]$OutputRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

# The original is pinned by version and NuGet content hash. No 3.x package had been published when this test was written, so it
# uses a 2.x package. It is a fixed fixture, not necessarily the newest 2.x release. Move the pin to a 3.x package once one
# exists, and review the conflicts it produces.
$originalVersion = '2.11.17'
$originalContentHash = 'NFiCxSnPfqk6z8PrPkHD+CR0EoAPyabA8BqmOLzfZ18b+sEF9owuW5ziCchw6sDtSXoU+CF2QRYGtmDNqZswRw=='

# The comparison checks the scaffold manifest only for its recorded application name.
$manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'scaffold-manifest.default.json') -Raw | ConvertFrom-Json
$name = $manifest.templateName
$applicationVersion = '1.4.0'
$customPackageVersion = '3.3.7'
$library = "src/$name.Catalog"
$webProject = "src/$name.Web/$name.Web.csproj"
$page = "src/$name.Web/Pages/Index.cshtml"
$customTests = "tests/$name.Web.Tests/CustomizationTests.cs"

# Each customization is identified by the files that hold it.
$customizations = [ordered]@{
    'Custom library'      = @($library, "$name.slnx")
    'Project reference'   = @($webProject)
    'Package dependency'  = @('Directory.Packages.props')
    'Application version' = @('Directory.Build.props')
    'Edited Razor page'   = @($page)
}

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$checks = [System.Collections.Generic.List[object]]::new()
$conflictRows = [System.Collections.Generic.List[object]]::new()
$facts = [ordered]@{}
$migrationSteps = @()

function Invoke-Native {
    # Returns standard output. Output of a failed command becomes part of the error.
    param(
        [Parameter(Mandatory = $true)][string]$Command,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    $output = @(& $Command @Arguments 2>&1)
    if ($LASTEXITCODE -ne 0) {
        $details = ($output | ForEach-Object { "$_" }) -join [Environment]::NewLine
        throw "$Command $($Arguments -join ' ') failed with exit code $LASTEXITCODE.$([Environment]::NewLine)$details"
    }

    $output | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] }
}

function Remove-AnsiCode {
    # The .NET CLI colors its output on CI runners even when it is redirected.
    param([AllowEmptyString()][string]$Text)

    $Text -replace '\e\[[0-9;]*m', ''
}

function Set-ProcessEnvironment {
    param([Parameter(Mandatory = $true)][hashtable]$Values)

    foreach ($variable in $Values.GetEnumerator()) {
        # PowerShell passes $null to a string parameter as '', which would set an empty variable instead of removing it.
        $value = if ($null -eq $variable.Value) { [NullString]::Value } else { $variable.Value }
        [Environment]::SetEnvironmentVariable($variable.Key, $value, 'Process')
    }
}

function Assert-Check {
    # Records the result for the report, then stops at the first failure.
    param([string]$Name, [bool]$Passed, [string]$Detail)

    $checks.Add([pscustomobject]@{ Name = $Name; Passed = $Passed; Detail = $Detail })
    if (-not $Passed) { throw "$Name failed. $Detail" }
    Write-Host "Passed: $Name$(if ($Detail) { " ($Detail)" })"
}

function Edit-Text {
    # Fails when the pattern is missing, so the fixture cannot silently stop making its change. A line feed in the
    # replacement follows the line endings of the file.
    param([string]$Path, [string]$Pattern, [string]$Replacement)

    $text = [System.IO.File]::ReadAllText($Path)
    if ($text.Contains("`r`n")) { $Replacement = $Replacement.Replace("`n", "`r`n") }
    $changed = [regex]::new($Pattern).Replace($text, $Replacement, 1)
    if ($changed -ceq $text) { throw "Pattern '$Pattern' did not change '$Path'." }
    [System.IO.File]::WriteAllText($Path, $changed)
}

function Add-Customizations {
    param([Parameter(Mandatory = $true)][string]$Root)

    New-Item -ItemType Directory -Path (Join-Path $Root $library) | Out-Null
    Set-Content -LiteralPath (Join-Path $Root "$library/$name.Catalog.csproj") -Value @'
<Project Sdk="Microsoft.NET.Sdk">

  <ItemGroup>
    <PackageReference Include="NodaTime" />
  </ItemGroup>

</Project>
'@
    Set-Content -LiteralPath (Join-Path $Root "$library/CatalogNotice.cs") -Value @"
using System.Globalization;
using NodaTime;

namespace $name.Catalog;

public static class CatalogNotice
{
    public static string UpdatedOn { get; } = new LocalDate(2026, 1, 15).ToString("uuuu-MM-dd", CultureInfo.InvariantCulture);
}
"@
    # These tests prove that the customizations work, not only that their text is present.
    Set-Content -LiteralPath (Join-Path $Root $customTests) -Value @"
using $name.Catalog;
using $name.Web.Tests.Extensions;
using $name.Web.Tests.Infrastructure;

namespace $name.Web.Tests;

public sealed class CustomizationTests
{
    [Fact]
    public async Task RootEndpoint_ShowsCatalogNotice()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        string body = await client.GetStringAsync("/", TestContext.Current.CancellationToken);

        Assert.Contains("Catalog updated 2026-01-15", body, StringComparison.Ordinal);
    }

    [Fact]
    public void Assemblies_KeepApplicationVersion()
    {
        var expected = new Version("$applicationVersion.0");

        Assert.Equal(expected, typeof(Program).Assembly.GetName().Version);
        Assert.Equal(expected, typeof(CatalogNotice).Assembly.GetName().Version);
    }
}
"@

    Edit-Text (Join-Path $Root "$name.slnx") '(?=    <Project Path="src/)' "    <Project Path=`"$library/$name.Catalog.csproj`" />`n"
    Edit-Text (Join-Path $Root $webProject) '(?=    <ProjectReference )' "    <ProjectReference Include=`"..\$name.Catalog\$name.Catalog.csproj`" />`n"
    Edit-Text (Join-Path $Root 'Directory.Packages.props') '(?=</Project>)' "  <ItemGroup>`n    <PackageVersion Include=`"NodaTime`" Version=`"$customPackageVersion`" />`n  </ItemGroup>`n"
    Edit-Text (Join-Path $Root $page) '(?=    </main>)' "        <p class=`"catalog-notice`">Catalog updated @$name.Catalog.CatalogNotice.UpdatedOn</p>`n"

    $properties = Join-Path $Root 'Directory.Build.props'
    Edit-Text $properties '(?<=<VersionPrefix>)[^<]+' $applicationVersion
    Edit-Text $properties '(?<=<AssemblyVersion>)[^<]+' "$applicationVersion.0"
    Edit-Text $properties '(?<=<FileVersion>)[^<]+' "$applicationVersion.0"
}

function Get-LocalEdit {
    # Describes the staged difference between a pristine scaffold and the application. Lock files are regenerated, so
    # they are checked by the locked restore instead.
    param([string]$Root, [string]$Scaffold, [string[]]$Paths)

    $diff = Invoke-Native git (@('-C', $Root, 'diff', '--cached', '--unified=0', '--no-renames', '--no-ext-diff', $Scaffold, '--') +
        $Paths + ':(exclude)*packages.lock.json')
    $lines = @($diff | Where-Object { $_ -notmatch '^(\+\+\+|---) ' })
    $added = @($lines | Where-Object { $_.StartsWith('+') })
    $removed = @($lines | Where-Object { $_.StartsWith('-') })

    # Removed lines are template text, such as the template's version, and may differ between scaffolds. Their number
    # may not: an extra one is a template change that the upgrade lost.
    "$($removed.Count) removed`n$($added -join "`n")"
}

function Get-LostCustomizations {
    param([string]$Root)

    foreach ($customization in $customizations.GetEnumerator()) {
        $before = Get-LocalEdit $application 'scaffold' $customization.Value
        $after = Get-LocalEdit $Root 'candidate' $customization.Value
        if ($before -cne $after) { $customization.Key }
    }
}

function Invoke-Validation {
    # Restores, builds and tests as docs/articles/upgrade-generated-application.md does.
    param([string]$Root, [string]$Label)

    Push-Location -LiteralPath $Root
    try {
        $solution = "$name.slnx"
        Invoke-Native dotnet @('restore', $solution, '--locked-mode') | Out-Null
        Assert-Check "$Label locked restore" $true "SDK $(Invoke-Native dotnet @('--version'))"
        Invoke-Native dotnet @('build', $solution, '--configuration', 'Release', '--no-restore') | Out-Null
        Assert-Check "$Label Release build" $true ''
        $output = @(Invoke-Native dotnet @('test', '--solution', $solution, '--configuration', 'Release', '--no-build', '--no-restore'))
        $passed = @($output | ForEach-Object { Remove-AnsiCode $_ } | Select-String -Pattern '^\s*succeeded: (\d+)' | ForEach-Object { [int]$_.Matches[0].Groups[1].Value })
        Assert-Check "$Label tests" ($passed.Count -eq 1 -and $passed[0] -gt 0) "$($passed -join ', ') passed"
    }
    finally {
        Pop-Location
    }

    $changed = @(Invoke-Native git @('-C', $Root, 'diff', '--name-only'))
    Assert-Check "$Label files unchanged by validation" ($changed.Count -eq 0) ($changed -join ', ')
}

function Update-LockFiles {
    param([string]$Root)

    Push-Location -LiteralPath $Root
    try { Invoke-Native dotnet @('restore', "$name.slnx", '--force-evaluate') | Out-Null }
    finally { Pop-Location }
    Invoke-Native git @('-C', $Root, 'add', '--all') | Out-Null
}

function Get-LockedDependency {
    # Lists what the lock files record about the application's own projects and the custom package, one line per fact.
    # NuGet writes the version range of a referenced project only where another project brings it in.
    param([string]$Root)

    foreach ($file in Get-ChildItem -LiteralPath $Root -Filter 'packages.lock.json' -File -Recurse | Sort-Object FullName) {
        $lock = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
        foreach ($package in $lock.dependencies.Values | ForEach-Object { $_.GetEnumerator() }) {
            if ($package.Value.type -ceq 'Direct' -and $package.Key -ceq 'NodaTime') {
                "$($file.Directory.Name): NodaTime $($package.Value.requested) resolved $($package.Value.resolved)"
            }
            if ($package.Value.type -cne 'Project' -or -not $package.Value.ContainsKey('dependencies')) { continue }
            foreach ($dependency in $package.Value.dependencies.GetEnumerator()) {
                if ($dependency.Key -like "$name.*" -or $dependency.Key -ceq 'NodaTime') {
                    "$($file.Directory.Name): $($package.Key) needs $($dependency.Key) $($dependency.Value)"
                }
            }
        }
    }
}

function Invoke-TemplatePatch {
    # Applies the delta to a worktree. Conflicts are resolved only where the upgrade guide gives a fixed rule. Any other
    # conflict needs a person, so the worktree is put back and nothing is applied.
    param([string]$Root, [string]$Case)

    $output = @(& git -C $Root apply --3way $patchPath 2>&1)
    $exitCode = $LASTEXITCODE
    $conflicts = @(Invoke-Native git @('-C', $Root, 'diff', '--name-only', '--diff-filter=U'))
    if ($exitCode -ne 0 -and $conflicts.Count -eq 0) {
        throw "The template patch could not be applied ($Case).$([Environment]::NewLine)$($output -join [Environment]::NewLine)"
    }

    $unresolved = @($conflicts | Where-Object { $_ -cne 'Directory.Build.props' -and $_ -notlike '*packages.lock.json' })
    foreach ($path in $conflicts) {
        $resolution = if ($path -cin $unresolved) { 'None. Needs a person; the upgrade stopped' }
        elseif ($unresolved.Count -gt 0) { 'Not attempted' }
        elseif ($path -ceq 'Directory.Build.props') { 'Kept the application version and merged the other template changes' }
        else { 'Kept the application copy, then regenerated it' }
        $conflictRows.Add([pscustomobject]@{ Case = $Case; Path = $path; Resolution = $resolution })
    }

    if ($unresolved.Count -gt 0) {
        Invoke-Native git @('-C', $Root, 'reset', '--quiet', '--hard') | Out-Null
        return $unresolved
    }

    foreach ($path in $conflicts) {
        if ($path -ceq 'Directory.Build.props') {
            # Take the application's side of the conflicting lines only.
            $versions = foreach ($stage in 2, 1, 3) {
                $file = Join-Path $workspace "merge-$stage"
                Set-Content -LiteralPath $file -Value (Invoke-Native git @('-C', $Root, 'show', ":${stage}:$path"))
                $file
            }
            Invoke-Native git (@('merge-file', '--ours') + $versions) | Out-Null
            Copy-Item -LiteralPath $versions[0] -Destination (Join-Path $Root $path) -Force
        }
        else {
            Invoke-Native git @('-C', $Root, 'checkout', '--ours', '--', $path) | Out-Null
        }
    }
}

function Get-CrossMajorSteps {
    # Steps that a minor or patch upgrade does not need.
    $sdk = foreach ($tag in 'scaffold', 'candidate') {
        ((Invoke-Native git @('-C', $application, 'show', "${tag}:global.json")) -join "`n" | ConvertFrom-Json).sdk.version
    }
    $framework = foreach ($tag in 'scaffold', 'candidate') {
        $properties = [xml]((Invoke-Native git @('-C', $application, 'show', "${tag}:Directory.Build.props")) -join "`n")
        $properties.SelectSingleNode('//TargetFramework').InnerText
    }
    $migrations = @(Invoke-Native git @('-C', $application, 'diff', '--name-only', '--no-renames', '--diff-filter=A', 'scaffold', 'candidate', '--', '*/Migrations/*') |
            Where-Object { $_ -notlike '*.Designer.cs' } | ForEach-Object { "``$($_.Split('/')[-1])``" })

    "Install the .NET SDK selected by ``global.json``: ``$($sdk[0])`` becomes ``$($sdk[1])``. Exercised."
    "Move every project from ``$($framework[0])`` to ``$($framework[1])``. The custom library inherits this from ``Directory.Build.props``. Exercised."
    'Regenerate every lock file with the new SDK. Exercised.'
    if ($migrations.Count -gt 0) {
        "Apply the added database migrations: $($migrations -join ', '). The generated tests run them, but not against existing application data."
    }
    'Review configuration, startup and deployment changes in the [2.x to 3.0 migration guide](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/docs/articles/v2-to-v3-migration.md). Not exercised.'
}

function Get-Report {
    param([AllowNull()][string]$Failure)

    '# Template upgrade test'
    ''
    "**Result: $(if ($Failure) { 'failed' } else { 'passed' }).**"
    if ($Failure) {
        ''
        '~~~text'
        # A failed build or test run prints its errors last.
        $lines = @((Remove-AnsiCode $Failure) -split '\r?\n')
        $lines | Select-Object -First 1
        $lines | Select-Object -Skip 1 | Select-Object -Last 60
        '~~~'
    }
    ''
    '## Inputs'
    ''
    '| Input | Value |'
    '|:---|:---|'
    foreach ($fact in $facts.GetEnumerator()) { "| $($fact.Key) | ``$($fact.Value)`` |" }
    ''
    if ((Test-Path -LiteralPath $patchPath) -and (Test-Path -LiteralPath (Join-Path $deltaRoot 'report.md'))) {
        'The template change itself is in `delta/report.md` and `delta/template.patch`.'
    }
    ''
    '## Cross-major migration steps'
    ''
    if ($migrationSteps.Count -gt 0) {
        'The two versions have different major versions. These steps are not part of an ordinary upgrade.'
        ''
        foreach ($step in $migrationSteps) { "- **Cross-major:** $step" }
    }
    elseif ($facts.Contains('Candidate version') -and $originalVersion.Split('.')[0] -eq $facts['Candidate version'].Split('.')[0]) {
        'None. Both versions have the same major version.'
    }
    else { 'Not determined.' }
    ''
    '## Conflicts'
    ''
    if ($conflictRows.Count -gt 0) {
        '| Case | File | Resolution |'
        '|:---|:---|:---|'
        foreach ($row in $conflictRows) { "| $($row.Case) | ``$($row.Path)`` | $($row.Resolution) |" }
    }
    else { 'None recorded.' }
    ''
    '## Checks'
    ''
    '| Check | Result | Detail |'
    '|:---|:---|:---|'
    foreach ($check in $checks) { "| $($check.Name) | $(if ($check.Passed) { 'Passed' } else { '**Failed**' }) | $($check.Detail) |" }
}

$buildProperties = [xml](Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Raw)
$packageId = [string]$buildProperties.SelectSingleNode('//TemplatePackageId').InnerText
$templateShortName = [string]$buildProperties.SelectSingleNode('//TemplateShortName').InnerText

$runId = [guid]::NewGuid().ToString('N').Substring(0, 8)
$OutputRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    Join-Path $repositoryRoot "artifacts/template-upgrade/$runId"
}
else {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputRoot)
}
$reportPath = Join-Path $OutputRoot 'upgrade-report.md'
$deltaRoot = Join-Path $OutputRoot 'delta'
$patchPath = Join-Path $deltaRoot 'template.patch'
foreach ($path in $reportPath, $deltaRoot) {
    if (Test-Path -LiteralPath $path) { throw "'$path' already exists. Choose another -OutputRoot." }
}
if (-not [string]::IsNullOrWhiteSpace($PackagePath)) { $PackagePath = (Resolve-Path -LiteralPath $PackagePath).Path }

# A short path outside the repository: Windows path limits apply, and the repository's global.json must not.
$workspace = Join-Path ([System.IO.Path]::GetTempPath()) "ncu-$runId"
$application = Join-Path $workspace 'app'
$upgrade = Join-Path $workspace 'up'
$conflictCase = Join-Path $workspace 'cf'
$gitConfig = Join-Path $workspace 'gitconfig'

$environment = @{
    DOTNET_CLI_HOME                    = Join-Path $workspace 'home'
    DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    DOTNET_ADD_GLOBAL_TOOLS_TO_PATH    = 'false'
    DOTNET_NOLOGO                      = 'true'
    DOTNET_CLI_UI_LANGUAGE             = 'en'
    # Build servers would outlive the test and hold files in the workspace open.
    MSBUILDDISABLENODEREUSE            = '1'
    DOTNET_CLI_USE_MSBUILD_SERVER      = '0'
    UseSharedCompilation               = 'false'
    GIT_CONFIG_NOSYSTEM                = '1'
    GIT_CONFIG_GLOBAL                  = $gitConfig
}
# Git hooks and wrappers export variables such as GIT_DIR that would redirect these commands to the caller's repository.
foreach ($variable in Get-ChildItem Env: | Where-Object { $_.Name -like 'GIT_*' -and -not $environment.ContainsKey($_.Name) }) {
    $environment[$variable.Name] = $null
}
$environment['GIT_INDEX_FILE'] = $null

$savedEnvironment = @{}
foreach ($variable in $environment.Keys) {
    $savedEnvironment[$variable] = [Environment]::GetEnvironmentVariable($variable, 'Process')
}

$failure = $null
# A collision must fail before cleanup takes ownership of the directory.
New-Item -ItemType Directory -Path $workspace | Out-Null
try {
    Set-Content -LiteralPath $gitConfig -Value @'
[user]
    name = Template upgrade test
    email = template-upgrade@example.invalid
[core]
    autocrlf = false
    safecrlf = false
    longpaths = true
    quotePath = false
'@
    Set-ProcessEnvironment $environment
    New-Item -ItemType Directory -Path $OutputRoot -Force | Out-Null
    $checkoutBefore = @(Invoke-Native git @('-C', $repositoryRoot, 'status', '--porcelain', '--untracked-files=all')) -join "`n"

    # Inputs
    $facts['Original version'] = $originalVersion
    $originalDirectory = Join-Path $workspace 'original'
    Invoke-Native dotnet @('package', 'download', "$packageId@$originalVersion", '--output', $originalDirectory, '--source', 'https://api.nuget.org/v3/index.json') | Out-Null
    $originalPackage = (Get-ChildItem -LiteralPath $originalDirectory -Filter '*.nupkg' -File -Recurse).FullName
    Invoke-Native dotnet @('nuget', 'verify', '--all', $originalPackage) | Out-Null
    $metadata = Get-Content -LiteralPath (Join-Path (Split-Path -Parent $originalPackage) '.nupkg.metadata') -Raw | ConvertFrom-Json
    $facts['Original content hash'] = $metadata.contentHash
    Assert-Check 'Pinned original package' ($metadata.contentHash -ceq $originalContentHash) 'Signature and content hash verified'

    if ([string]::IsNullOrWhiteSpace($PackagePath)) {
        $project = Join-Path $PSScriptRoot 'NetCoreApplicationTemplate.Template.csproj'
        Invoke-Native dotnet @('pack', $project, '--configuration', 'Release', '--output', (Join-Path $workspace 'pack')) | Out-Null
        $PackagePath = (Get-ChildItem -LiteralPath (Join-Path $workspace 'pack') -Filter '*.nupkg' -File).FullName
    }
    $facts['Candidate package'] = [System.IO.Path]::GetFileName($PackagePath)
    $facts['Candidate SHA-256'] = (Get-FileHash -LiteralPath $PackagePath -Algorithm SHA256).Hash.ToLowerInvariant()

    # The delta, from the same package files
    Invoke-Native pwsh @(
        '-NoProfile', '-NonInteractive', '-File', (Join-Path $PSScriptRoot 'Compare-TemplateVersions.ps1'),
        '-Original', $originalPackage, '-Candidate', $PackagePath, '-Name', $name,
        '-AuthProvider', 'cookie', '-DbProvider', 'sqlite', '-OutputRoot', $deltaRoot, '-Patch') | Out-Null
    $deltaReport = Get-Content -LiteralPath (Join-Path $deltaRoot 'report.md') -Raw
    if ($deltaReport -notmatch '\| Version \| `[^`]+` \| `(?<version>[^`]+)` \|') { throw 'The delta report does not state the candidate version.' }
    $facts['Candidate version'] = $Matches.version
    $checkoutVersion = $buildProperties.SelectSingleNode('//VersionPrefix').InnerText
    Assert-Check 'Candidate matches checkout version' ($facts['Candidate version'] -ceq $checkoutVersion) "Expected $checkoutVersion, found $($facts['Candidate version'])"
    Assert-Check 'Candidate scaffold manifest' ($deltaReport -cmatch '(?m)^- Scaffold manifest: candidate passed\r?$') "Validated $name"
    $facts['Application'] = "$name $applicationVersion, --authProvider cookie --dbProvider sqlite"
    if ($deltaReport -notmatch '\| Scaffold tree \| `(?<original>[0-9a-f]+)` \| `(?<candidate>[0-9a-f]+)` \|') { throw 'The delta report does not state the scaffold trees.' }
    $expectedTrees = $Matches

    # The application, as its maintainers would have it before the upgrade
    $hive = Join-Path $workspace 'hive'
    Invoke-Native dotnet @('new', 'install', $originalPackage, '--debug:custom-hive', $hive) | Out-Null
    Invoke-Native dotnet @(
        'new', $templateShortName, '--name', $name, '--output', $application, '--authProvider=cookie', '--dbProvider=sqlite',
        '--skipRestore=true', '--no-update-check', '--debug:custom-hive', $hive) | Out-Null
    Invoke-Native git @('init', '--quiet', '--initial-branch=main', $application) | Out-Null
    # Source Link warns about a repository without a remote, and CI builds treat warnings as errors. Nothing contacts it.
    Invoke-Native git @('-C', $application, 'remote', 'add', 'origin', 'https://github.com/contoso/portal.git') | Out-Null
    Invoke-Native git @('-C', $application, 'add', '--all', '--force') | Out-Null
    Invoke-Native git @('-C', $application, 'commit', '--quiet', '--message', "Generate application from $originalVersion") | Out-Null
    Invoke-Native git @('-C', $application, 'tag', 'scaffold') | Out-Null
    $originalTree = Invoke-Native git @('-C', $application, 'rev-parse', 'scaffold^{tree}')
    Assert-Check 'Original scaffold matches the delta' ($originalTree -ceq $expectedTrees.original) "Tree $originalTree"

    # A pristine candidate in the same repository shows afterwards what differs from the template.
    $env:GIT_INDEX_FILE = Join-Path $workspace 'candidate-index'
    try {
        Invoke-Native git @('-C', $application, 'read-tree', 'scaffold') | Out-Null
        Invoke-Native git @('-C', $application, 'apply', '--cached', $patchPath) | Out-Null
        $candidateTree = Invoke-Native git @('-C', $application, 'write-tree')
    }
    finally {
        [Environment]::SetEnvironmentVariable('GIT_INDEX_FILE', [NullString]::Value, 'Process')
    }
    Assert-Check 'Delta produces the candidate scaffold' ($candidateTree -ceq $expectedTrees.candidate) "Tree $candidateTree"
    $candidateCommit = Invoke-Native git @('-C', $application, 'commit-tree', $candidateTree, '-m', 'Candidate scaffold')
    Invoke-Native git @('-C', $application, 'tag', 'candidate', $candidateCommit) | Out-Null

    if ($originalVersion.Split('.')[0] -ne $facts['Candidate version'].Split('.')[0]) { $migrationSteps = @(Get-CrossMajorSteps) }

    Add-Customizations $application
    Update-LockFiles $application
    Invoke-Native git @('-C', $application, 'commit', '--quiet', '--message', 'Customize application') | Out-Null
    Invoke-Native git @('-C', $application, 'tag', 'pre-upgrade') | Out-Null
    Invoke-Validation $application 'Before upgrade:'

    # The upgrade
    Invoke-Native git @('-C', $application, 'worktree', 'add', '--quiet', '-b', 'upgrade', $upgrade, 'pre-upgrade') | Out-Null
    $unresolved = @(Invoke-TemplatePatch $upgrade 'Upgrade')
    Assert-Check 'Upgrade applies without unexpected conflicts' ($unresolved.Count -eq 0) ($unresolved -join ', ')
    # Version customizations make the upgraded props file different from the pristine candidate.
    # Check its consumer boundary directly before restoring the application.
    $props = Get-Content -LiteralPath (Join-Path $upgrade 'Directory.Build.props') -Raw
    $rules = @($manifest.forbiddenContentPatterns | Where-Object path -eq 'Directory.Build.props')
    Assert-Check 'After upgrade: build property restrictions' ($rules.Count -gt 0) "$($rules.Count) manifest rule(s)"
    foreach ($rule in $rules) {
        Assert-Check "After upgrade: excludes $($rule.description)" ($props -notmatch $rule.pattern) 'Directory.Build.props'
    }
    Update-LockFiles $upgrade
    $lost = @(Get-LostCustomizations $upgrade)
    foreach ($customization in $customizations.Keys) {
        Assert-Check "After upgrade: '$customization' kept" ($customization -cnotin $lost) ''
    }

    # The regenerated lock files must describe the application, not the template: its version, its library and its package.
    $catalog = "$name.Catalog".ToLowerInvariant()
    $web = "$name.Web".ToLowerInvariant()
    $expected = @(
        "$name.Catalog: NodaTime [$customPackageVersion, ) resolved $customPackageVersion"
        "$name.Web: $catalog needs NodaTime [$customPackageVersion, )"
        "$name.Web.Tests: $catalog needs NodaTime [$customPackageVersion, )"
        "$name.Web.Tests: $web needs $name.Catalog [$applicationVersion, )"
        "$name.Web.Tests: $web needs $name.Infrastructure [$applicationVersion, )"
    )
    $difference = @(Compare-Object $expected @(Get-LockedDependency $upgrade) -CaseSensitive | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
    $detail = if ($difference.Count -gt 0) { $difference -join '; ' } else { "Internal ranges [$applicationVersion, ), NodaTime $customPackageVersion" }
    Assert-Check 'After upgrade: lock files keep internal ranges and the custom package' ($difference.Count -eq 0) $detail

    # Lock files aside, the application must differ from each scaffold in the same files. Any other file is a template
    # change that was lost or an edit that was not intended.
    $changedFiles = foreach ($side in @($application, 'scaffold'), @($upgrade, 'candidate')) {
        , @(Invoke-Native git @('-C', $side[0], 'diff', '--cached', '--name-only', '--no-renames', $side[1], '--', ':(exclude)*packages.lock.json'))
    }
    $difference = @(Compare-Object $changedFiles[0] $changedFiles[1] | ForEach-Object InputObject)
    Assert-Check 'After upgrade: only the customized files differ from the candidate' ($difference.Count -eq 0) ($difference -join ', ')
    Invoke-Validation $upgrade 'After upgrade:'
    Invoke-Native git @('-C', $upgrade, 'commit', '--quiet', '--message', "Upgrade to $($facts['Candidate version'])") | Out-Null

    # Failing case: a central version changes and the lock files do not.
    Edit-Text (Join-Path $upgrade 'Directory.Packages.props') "(?<=`"NodaTime`" Version=`")$([regex]::Escape($customPackageVersion))" '3.3.6'
    Push-Location -LiteralPath $upgrade
    try {
        $output = Remove-AnsiCode (@(& dotnet restore "$name.slnx" --locked-mode 2>&1) -join "`n")
        $exitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }
    $changed = @(Invoke-Native git @('-C', $upgrade, 'diff', '--name-only'))
    Assert-Check 'Stale lock file: locked restore fails' ($exitCode -ne 0 -and $output -cmatch 'error NU1004: .*NodaTime') "Exit code $exitCode, NU1004"
    Assert-Check 'Stale lock file: not rewritten' ($changed.Count -eq 1 -and $changed[0] -ceq 'Directory.Packages.props') "Changed: $($changed -join ', ')"
    Invoke-Native git @('-C', $upgrade, 'reset', '--quiet', '--hard') | Out-Null

    # Failing case: the application version changes and the lock files do not. Locked restore does not compare the version
    # of a referenced project, so this is found by regenerating the lock files and comparing them.
    $nextVersion = '1.5.0'
    Edit-Text (Join-Path $upgrade 'Directory.Build.props') '(?<=<VersionPrefix>)[^<]+' $nextVersion
    Update-LockFiles $upgrade
    $changed = @(Invoke-Native git @('-C', $upgrade, 'diff', '--cached', '--name-only', '--', '*packages.lock.json'))
    Assert-Check 'Stale internal range: found by regenerating' ($changed.Count -eq 1 -and $changed[0] -ceq "tests/$name.Web.Tests/packages.lock.json") "Changed: $($changed -join ', ')"
    # A change elsewhere in the same lock file is not evidence that both project ranges advanced.
    $updated = $expected | ForEach-Object { $_.Replace("[$applicationVersion, )", "[$nextVersion, )") }
    $difference = @(Compare-Object $updated @(Get-LockedDependency $upgrade) -CaseSensitive |
        ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" })
    Assert-Check 'Stale internal range: both references updated and custom package retained' ($difference.Count -eq 0) ($difference -join '; ')
    Invoke-Native git @('-C', $upgrade, 'reset', '--quiet', '--hard') | Out-Null

    # Failing case: the project reference is dropped while resolving the upgrade.
    Edit-Text (Join-Path $upgrade $webProject) "[^\n]*$([regex]::Escape("$name.Catalog.csproj"))[^\n]*\n" ''
    Invoke-Native git @('-C', $upgrade, 'add', '--all') | Out-Null
    $lost = @(Get-LostCustomizations $upgrade)
    Assert-Check 'Dropped reference: detected' ($lost.Count -eq 1 -and $lost[0] -ceq 'Project reference') "Reported as lost: $($lost -join ', ')"
    Push-Location -LiteralPath $upgrade
    try {
        $output = Remove-AnsiCode (@(& dotnet build "$name.slnx" --configuration Release 2>&1) -join "`n")
        $exitCode = $LASTEXITCODE
    }
    finally {
        Pop-Location
    }
    $compilerError = [regex]::Match($output, "Index\.cshtml.*error (?<code>CS\d+): .*'Catalog'")
    Assert-Check 'Dropped reference: Release build fails' ($exitCode -ne 0 -and $compilerError.Success) "Exit code $exitCode, $($compilerError.Groups['code'].Value) in the edited page"

    # Conflict case: the application edited page text that the template also changed.
    Invoke-Native git @('-C', $application, 'worktree', 'add', '--quiet', '-b', 'conflict', $conflictCase, 'pre-upgrade') | Out-Null
    $conflictPage = Join-Path $conflictCase $page
    Edit-Text $conflictPage 'A reusable, production-oriented' 'The Contoso customer portal, a production-oriented'
    Invoke-Native git @('-C', $conflictCase, 'commit', '--quiet', '--all', '--message', 'Edit landing page text') | Out-Null
    $pageHash = (Get-FileHash -LiteralPath $conflictPage).Hash
    $unresolved = @(Invoke-TemplatePatch $conflictCase 'Conflict case')
    Assert-Check 'Conflict case: upgrade stops at the edited page' ($unresolved.Count -eq 1 -and $unresolved[0] -ceq $page) "Unresolved: $($unresolved -join ', ')"
    $status = @(Invoke-Native git @('-C', $conflictCase, 'status', '--porcelain'))
    Assert-Check 'Conflict case: edited page intact' ((Get-FileHash -LiteralPath $conflictPage).Hash -ceq $pageHash -and $status.Count -eq 0) 'Same bytes, clean worktree'

    # The delta was applied to worktrees of the fixture only.
    $status = @(Invoke-Native git @('-C', $application, 'status', '--porcelain'))
    $checkoutAfter = @(Invoke-Native git @('-C', $repositoryRoot, 'status', '--porcelain', '--untracked-files=all')) -join "`n"
    Assert-Check 'Original application and this checkout unchanged' ($status.Count -eq 0 -and $checkoutAfter -ceq $checkoutBefore) ''
}
catch {
    $failure = $_.Exception.Message
    throw
}
finally {
    try {
        if (Test-Path -LiteralPath $OutputRoot -PathType Container) {
            $temporaryReport = Join-Path $workspace 'upgrade-report.md'
            Set-Content -LiteralPath $temporaryReport -Value (@(Get-Report -Failure $failure) -join "`n") -Encoding utf8
            [IO.File]::Copy($temporaryReport, $reportPath, $false)
            Write-Host "Report: $reportPath"
        }
    }
    finally {
        Set-ProcessEnvironment $savedEnvironment
        if (Test-Path -LiteralPath $workspace) {
            Remove-Item -LiteralPath $workspace -Recurse -Force -ErrorAction Continue
        }
    }
}

Write-Host 'Template upgrade test passed.'
