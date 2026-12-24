#requires -Version 7.4
<#
.SYNOPSIS
Tests eng/Compare-TemplateVersions.ps1 with packages derived from a locally packed template.

.DESCRIPTION
Each fixture is a copy of the package with known changes, so the tests need no published version and no network access.
The tests also confirm that successful and failed comparisons leave this repository and the installed templates alone.

.PARAMETER PackagePath
The packed template to derive fixtures from. The template is packed from this checkout when it is omitted.
#>
[CmdletBinding()]
param(
    [string]$PackagePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$comparisonScript = Join-Path $PSScriptRoot 'Compare-TemplateVersions.ps1'
$testRoot = Join-Path ([System.IO.Path]::GetTempPath()) "nct-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
$testHome = Join-Path $testRoot 'home'
$testTemp = Join-Path $testRoot 't'
$results = Join-Path $testRoot 'results'
$failures = [System.Collections.Generic.List[string]]::new()

function Assert-Test {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) { $failures.Add($Message) }
}

function Assert-None {
    param([AllowNull()][object[]]$Items, [string]$Message)

    if ($Items) { $failures.Add("${Message}: $($Items -join ', ')") }
}

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments)

    $output = & $Command @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "$Command $($Arguments -join ' ') failed with exit code $LASTEXITCODE.`n$($output -join "`n")"
    }

    $output
}

function Set-ProcessEnvironment {
    param([Parameter(Mandatory = $true)][hashtable]$Values)

    foreach ($variable in $Values.GetEnumerator()) {
        # PowerShell passes $null to a string parameter as '', which would set an empty variable instead of removing it.
        $value = if ($null -eq $variable.Value) { [NullString]::Value } else { $variable.Value }
        [Environment]::SetEnvironmentVariable($variable.Key, $value, 'Process')
    }
}

function Edit-Text {
    # Fails when the pattern is missing, so a fixture cannot silently stop making its change.
    param([string]$Path, [string]$Pattern, [string]$Replacement)

    $text = Get-Content -LiteralPath $Path -Raw
    $changed = [regex]::new($Pattern).Replace($text, $Replacement, 1)
    if ($changed -ceq $text) { throw "Fixture pattern '$Pattern' did not change '$Path'." }
    Set-Content -LiteralPath $Path -Value $changed -NoNewline
}

function New-FixturePackage {
    param([string]$Label, [string]$Version, [scriptblock]$Change)

    $directory = Join-Path $testRoot "fixtures/$Label"
    [System.IO.Compression.ZipFile]::ExtractToDirectory($PackagePath, $directory)
    $nuspec = (Get-ChildItem -LiteralPath $directory -Filter '*.nuspec' -File).FullName
    if ($Version -ne $baseVersion) {
        Edit-Text $nuspec '<version>[^<]+</version>' "<version>$Version</version>"
    }

    & $Change (Join-Path $directory 'content') $nuspec | Out-Null
    $package = Join-Path $testRoot "$Label.nupkg"
    [System.IO.Compression.ZipFile]::CreateFromDirectory($directory, $package)
    $package
}

function Get-RepositorySnapshot {
    # Includes .git, so a new ref, object or index write is a difference. Editor and build directories are skipped
    # because other programs may write to them while the tests run.
    Get-ChildItem -LiteralPath $repositoryRoot -Force |
        Where-Object Name -NotIn '.vs', '.idea', '.vscode' |
        ForEach-Object { $_; if ($_.PSIsContainer) { Get-ChildItem -LiteralPath $_.FullName -Recurse -File -Force } } |
        Where-Object { -not $_.PSIsContainer -and $_.FullName -notmatch '[/\\](bin|obj)[/\\]' } |
        ForEach-Object { "$($_.FullName)|$($_.Length)|$($_.LastWriteTimeUtc.Ticks)" }
}

function Get-InstalledTemplateSnapshot {
    Get-ChildItem -LiteralPath $testHome -Recurse -File -Force |
        ForEach-Object { "$($_.FullName)|$((Get-FileHash -LiteralPath $_.FullName).Hash)" }
}

function Invoke-Comparisons {
    # Runs the cases side by side, then checks that none of them touched the repository, the installed templates or the
    # temporary directory. GIT_DIR and GIT_WORK_TREE point at this repository, as they do inside a Git hook.
    param([string]$Description, [System.Collections.IDictionary]$Cases)

    $repositoryBefore = @(Get-RepositorySnapshot)
    $templatesBefore = @(Get-InstalledTemplateSnapshot)
    $env:GIT_DIR = (Join-Path $repositoryRoot '.git')
    $env:GIT_WORK_TREE = $repositoryRoot
    try {
        $outcomes = @($Cases.GetEnumerator() | ForEach-Object -ThrottleLimit 4 -Parallel {
                $arguments = @('-NoProfile', '-NonInteractive', '-File', $using:comparisonScript) + $_.Value
                if ('-OutputRoot' -notin $_.Value) { $arguments += @('-OutputRoot', (Join-Path $using:results $_.Key)) }
                $output = (& pwsh @arguments 2>&1 | ForEach-Object { "$_" }) -join "`n"
                # PowerShell wraps and colors error text to fit the console.
                $plain = $output -replace '\e\[[0-9;]*m', '' -replace '\s*\n\s*\|?\s*', ' '
                [pscustomobject]@{ Name = $_.Key; ExitCode = $LASTEXITCODE; Output = $plain }
            })
    }
    finally {
        $env:GIT_DIR = $null
        $env:GIT_WORK_TREE = $null
    }

    Assert-None (Compare-Object $repositoryBefore @(Get-RepositorySnapshot)) "$Description changed the repository"
    Assert-None (Compare-Object $templatesBefore @(Get-InstalledTemplateSnapshot)) "$Description changed the installed templates"
    Assert-None (Get-ChildItem -LiteralPath $testTemp -Filter 'nc-*' -Force) "$Description left temporary files"

    $outcomes
}

function Get-Result {
    param([string]$Case, [string]$File)

    $path = Join-Path $results "$Case/$File"
    if (Test-Path -LiteralPath $path) { return Get-Content -LiteralPath $path -Raw }
    $failures.Add("Case '$Case' did not write $File.")
    ''
}

function Assert-ReportRow {
    param([string]$Report, [string]$Description, [string]$Row)

    Assert-Test ($Report.Contains($Row, [StringComparison]::Ordinal)) "The report must show $Description as: $Row"
}

$environment = @{
    DOTNET_CLI_HOME                    = $testHome
    DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    DOTNET_ADD_GLOBAL_TOOLS_TO_PATH    = 'false'
    DOTNET_NOLOGO                      = 'true'
    GIT_DIR                            = $null
    GIT_WORK_TREE                      = $null
    GIT_INDEX_FILE                     = $null
    TMPDIR                             = $testTemp
    TEMP                               = $testTemp
    TMP                                = $testTemp
}
$savedEnvironment = @{}
foreach ($variable in $environment.Keys) {
    $savedEnvironment[$variable] = [Environment]::GetEnvironmentVariable($variable, 'Process')
}

# Only clean up a directory this run created.
New-Item -ItemType Directory -Path $testRoot | Out-Null
try {
    New-Item -ItemType Directory -Path $testHome, $testTemp, $results, (Join-Path $testRoot 'fixtures') | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    if ([string]::IsNullOrWhiteSpace($PackagePath)) {
        $project = Join-Path $PSScriptRoot 'NetCoreApplicationTemplate.Template.csproj'
        Invoke-Checked dotnet @('pack', $project, '--configuration', 'Release', '--output', (Join-Path $testRoot 'pack')) | Out-Null
        $PackagePath = (Get-ChildItem -LiteralPath (Join-Path $testRoot 'pack') -Filter '*.nupkg' -File).FullName
    }
    $PackagePath = (Resolve-Path -LiteralPath $PackagePath).Path
    $baseVersion = [string]([xml](Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Raw)).SelectSingleNode('//VersionPrefix').InnerText

    Set-ProcessEnvironment $environment

    # An existing registration of the same template, which every comparison must leave alone.
    Invoke-Checked dotnet @('new', 'install', $PackagePath) | Out-Null

    $transitive = @{}
    $changedPackage = New-FixturePackage 'changed' '99.0.0' {
        param($Content)
        $web = Join-Path $Content 'src/ProjectTemplate.Web'
        Set-Content -LiteralPath (Join-Path $web 'FixtureAdded.cs') -Value 'namespace ProjectTemplate.Web;'
        Remove-Item -LiteralPath (Join-Path $Content '.env.example') -Force
        Add-Content -LiteralPath (Join-Path $web 'Program.cs') -Value '// Fixture edit.'
        Add-Content -LiteralPath (Join-Path $Content 'docker-compose.yml') -Value '# Fixture edit.'
        Edit-Text (Join-Path $Content 'Directory.Packages.props') '(?<=Include="Serilog\.AspNetCore" Version=")[^"]+' '99.1.0'
        Edit-Text (Join-Path $Content 'global.json') '(?<="version": ")[^"]+' '99.2.0'
        Edit-Text (Join-Path $Content 'Dockerfile') '(?<=dotnet/sdk:)[^@\s]+' '99.3.0'
        Edit-Text (Join-Path $Content '.template.content/src/ProjectTemplate.Web/appsettings.json') '(?<="Default": )"Information"' '"Fixture"'
        Edit-Text (Join-Path $Content 'Directory.Build.props') '<Nullable>[^<]+' '<Nullable>fixture'

        $lockPath = Join-Path $Content 'src/ProjectTemplate.Infrastructure/packages.lock.json'
        $lock = Get-Content -LiteralPath $lockPath -Raw | ConvertFrom-Json -AsHashtable
        $package = @($lock.dependencies.Values)[0].GetEnumerator() | Where-Object { $_.Value.type -eq 'Transitive' } | Select-Object -First 1
        $transitive.Name = $package.Key
        $package.Value.resolved = '99.4.0'
        $lock | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $lockPath
    }

    $succeeded = Invoke-Comparisons 'A successful comparison' ([ordered]@{
            'identical' = @('-Original', $PackagePath, '-Candidate', $PackagePath, '-Patch')
            'changed'   = @('-Original', $PackagePath, '-Candidate', $changedPackage, '-Patch')
            'options'   = @('-Original', $PackagePath, '-Candidate', $PackagePath, '-Name', 'FixturePortal', '-AuthProvider', 'none', '-DbProvider', 'sqlserver')
        })
    foreach ($outcome in $succeeded) {
        Assert-Test ($outcome.ExitCode -eq 0) "Case '$($outcome.Name)' must succeed; exit code $($outcome.ExitCode): $($outcome.Output)"
    }

    $identicalReport = Get-Result 'identical' 'report.md'
    Assert-ReportRow $identicalReport 'identical packages' 'No differences. Both packages generate the same application.'
    Assert-ReportRow $identicalReport 'the manifest check' 'Scaffold manifest: candidate passed'
    Assert-Test ([string]::IsNullOrEmpty((Get-Result 'identical' 'template.patch'))) 'Identical packages must produce an empty patch.'

    $optionsReport = Get-Result 'options' 'report.md'
    Assert-ReportRow $optionsReport 'the application name' '- Application name: `FixturePortal`'
    Assert-ReportRow $optionsReport 'the options' '- Options: `--authProvider none --dbProvider sqlserver`'
    Assert-Test (-not (Test-Path -LiteralPath (Join-Path $results 'options/template.patch'))) 'A patch must be written only on request.'

    $changedReport = Get-Result 'changed' 'report.md'
    $lockLabel = '`packages.lock.json (transitive)`'
    Assert-ReportRow $changedReport 'an added file' '| Added | Source | +1 -0 | `src/ContosoSecurityPortal.Web/FixtureAdded.cs` |'
    Assert-ReportRow $changedReport 'a deleted file' '| Deleted | Configuration |'
    Assert-ReportRow $changedReport 'the deleted path' '| *whole file* | `.env.example` | `present` | *absent* |'
    Assert-ReportRow $changedReport 'an edited file' '| Edited | Source | +1 -0 | `src/ContosoSecurityPortal.Web/Program.cs` |'
    Assert-ReportRow $changedReport 'the file counts' '| 1 | 1 | 8 |'
    Assert-Test ($changedReport -match '\| `Serilog\.AspNetCore` \| `Directory\.Packages\.props` \| `[^`]+` \| `99\.1\.0` \|') 'The report must show the central package version change.'
    Assert-Test ($changedReport -match '\| `\.NET SDK` \| `global\.json` \| `[^`]+` \| `99\.2\.0` \|') 'The report must show the SDK version change.'
    Assert-Test ($changedReport -match '\| `mcr\.microsoft\.com/dotnet/sdk` \| `Dockerfile` \| `[^`]+` \| `99\.3\.0[^`]*` \|') 'The report must show the container image change.'
    Assert-Test ($changedReport -match "\| ``$([regex]::Escape($transitive.Name))`` \| $([regex]::Escape($lockLabel)) \| [^|]+ \| ``[^``]*99\.4\.0") 'The report must show the transitive package change.'
    Assert-Test ($changedReport -match '\| `Serilog:MinimumLevel:Default` \| `src/ContosoSecurityPortal\.Web/appsettings\.json` \| `"Information"` \| `"Fixture"` \|') 'The report must show the application setting change.'
    Assert-Test ($changedReport -match '\| `Nullable` \| `Directory\.Build\.props` \| `[^`]+` \| `fixture` \|') 'The report must show the build property change.'
    Assert-ReportRow $changedReport 'an edited configuration file' '| *whole file* | `docker-compose.yml` | `present` | `edited` |'

    # The patch must turn an independently generated original into exactly the candidate.
    if ($changedReport -match '\| Scaffold tree \| `(?<original>[0-9a-f]+)` \| `(?<candidate>[0-9a-f]+)` \|') {
        $expected = $Matches
        $application = Join-Path $testRoot 'application'
        Invoke-Checked dotnet @('new', 'netcoreapp-template', '--name', 'ContosoSecurityPortal', '--output', $application, '--skipRestore=true', '--no-update-check') | Out-Null
        Invoke-Checked git @('init', '--quiet', $application) | Out-Null
        Invoke-Checked git @('-C', $application, '-c', 'core.safecrlf=false', '-c', 'core.longpaths=true', 'add', '--all', '--force') | Out-Null
        $originalTree = Invoke-Checked git @('-C', $application, 'write-tree')
        Assert-Test ($originalTree -ceq $expected.original) "The original tree must match an ordinary scaffold; expected $originalTree, found $($expected.original)."
        Invoke-Checked git @('-C', $application, 'apply', '--cached', (Join-Path $results 'changed/template.patch')) | Out-Null
        $patchedTree = Invoke-Checked git @('-C', $application, 'write-tree')
        Assert-Test ($patchedTree -ceq $expected.candidate) "The patched tree must match the candidate; expected $($expected.candidate), found $patchedTree."
    }
    else {
        $failures.Add('The report must record both scaffold trees.')
    }

    $wrongId = New-FixturePackage 'wrong-id' '99.0.0' {
        param($Content, $Nuspec)
        Edit-Text $Nuspec '<id>[^<]+</id>' '<id>Fixture.OtherTemplate</id>'
    }
    $brokenTemplate = New-FixturePackage 'broken' '99.0.0' {
        param($Content)
        Set-Content -LiteralPath (Join-Path $Content '.template.config/template.json') -Value '{ not json'
    }
    $variableTemplate = New-FixturePackage 'variable' '99.0.0' {
        param($Content)
        Edit-Text (Join-Path $Content '.template.config/template.json') '"symbols": \{' '"symbols": { "fixtureNoise": { "type": "generated", "generator": "guid", "replaces": "FIXTURE-NOISE" },'
        Add-Content -LiteralPath (Join-Path $Content '.template.content/README.md') -Value 'FIXTURE-NOISE'
    }
    $leakyTemplate = New-FixturePackage 'leaky' $baseVersion {
        param($Content)
        Edit-Text (Join-Path $Content 'Directory.Build.props') '<PropertyGroup>' '<PropertyGroup><TemplatePackageId>Fixture</TemplatePackageId>'
    }
    $incompleteTemplate = New-FixturePackage 'incomplete' $baseVersion {
        param($Content)
        Remove-Item -LiteralPath (Join-Path $Content 'docker-compose.yml')
    }
    New-Item -ItemType Directory -Path (Join-Path $testRoot 'occupied') | Out-Null
    Set-Content -LiteralPath (Join-Path $testRoot 'occupied/report.md') -Value 'Existing report'

    $same = @('-Original', $PackagePath, '-Candidate')
    $failureCases = [ordered]@{
        'unsupported-option'  = @{ Arguments = $same + @($PackagePath, '-DbProvider', 'oracle'); Error = "Unsupported option combination 'cookie \+ oracle'" }
        'invalid-name'        = @{ Arguments = $same + @($PackagePath, '-Name', '../Escape'); Error = 'must be a simple C# identifier' }
        'missing-package'     = @{ Arguments = $same + @((Join-Path $testRoot 'missing.nupkg')); Error = 'missing\.nupkg' }
        'floating-version'    = @{ Arguments = $same + @('99.*'); Error = 'neither an exact package version nor a \.nupkg file' }
        'wrong-package'       = @{ Arguments = $same + @($wrongId); Error = "contains 'Fixture\.OtherTemplate'" }
        'broken-template'     = @{ Arguments = $same + @($brokenTemplate); Error = 'dotnet new .* failed with exit code' }
        'variable-output'     = @{ Arguments = $same + @($variableTemplate); Error = 'generated different output for the same inputs: README\.md' }
        'maintainer-leak'     = @{ Arguments = $same + @($leakyTemplate); Error = 'maintainer packaging properties' }
        'incomplete-scaffold' = @{ Arguments = $same + @($incompleteTemplate); Error = 'Expected scaffolded file was missing: docker-compose\.yml' }
        'occupied-output'     = @{ Arguments = $same + @($PackagePath, '-OutputRoot', (Join-Path $testRoot 'occupied')); Error = 'already exists' }
    }
    $caseArguments = [ordered]@{}
    foreach ($case in $failureCases.GetEnumerator()) { $caseArguments[$case.Key] = $case.Value.Arguments }

    foreach ($outcome in Invoke-Comparisons 'A failed comparison' $caseArguments) {
        Assert-Test ($outcome.ExitCode -ne 0) "Case '$($outcome.Name)' must return a nonzero exit code."
        Assert-Test ($outcome.Output -match $failureCases[$outcome.Name].Error) "Case '$($outcome.Name)' must explain the failure; output: $($outcome.Output)"
        Assert-Test (-not (Test-Path -LiteralPath (Join-Path $results $outcome.Name))) "Case '$($outcome.Name)' must not write results."
    }
    Assert-Test ((Get-Content -LiteralPath (Join-Path $testRoot 'occupied/report.md') -Raw).Trim() -ceq 'Existing report') 'An existing report must not be overwritten.'
}
finally {
    Set-ProcessEnvironment $savedEnvironment
    if (Test-Path -LiteralPath $testRoot) {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction Continue
    }
}

if ($failures.Count -gt 0) {
    throw "Template comparison tests failed:`n- $($failures -join "`n- ")"
}

Write-Host 'Template comparison tests passed.'
