[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ScaffoldRoot,

    [string]$ManifestPath = './eng/scaffold-manifest.default.json',

    [switch]$Generate
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot

function Resolve-RepositoryPath {
    param([string]$Path)

    if ([System.IO.Path]::IsPathRooted($Path)) {
        return $Path
    }

    return Join-Path $repoRoot $Path
}

function Convert-ToManifestPath {
    param([string]$Path)

    return $Path.Replace([System.IO.Path]::DirectorySeparatorChar, '/').Replace([System.IO.Path]::AltDirectorySeparatorChar, '/')
}

function Test-ManifestPattern {
    param(
        [string]$Path,
        [string]$Pattern
    )

    $normalizedPath = Convert-ToManifestPath $Path
    $normalizedPattern = Convert-ToManifestPath $Pattern

    if ($normalizedPattern.EndsWith('/*', [System.StringComparison]::Ordinal)) {
        $prefix = $normalizedPattern.Substring(0, $normalizedPattern.Length - 1)
        return $normalizedPath.StartsWith($prefix, [System.StringComparison]::Ordinal)
    }

    return $normalizedPath -eq $normalizedPattern
}

function Get-ScaffoldFiles {
    param([string]$Root)

    return Get-ChildItem -LiteralPath $Root -Recurse -File -Force |
        Where-Object {
            $_.FullName -notmatch '[/\\](bin|obj)[/\\]' -and
            $_.FullName -notmatch '[/\\]Logs[/\\]'
        } |
        ForEach-Object {
            $relativePath = [System.IO.Path]::GetRelativePath($Root, $_.FullName)
            Convert-ToManifestPath $relativePath
        } |
        Sort-Object
}

function Get-ScaffoldDirectories {
    param([string]$Root)

    return Get-ChildItem -LiteralPath $Root -Recurse -Directory -Force |
        Where-Object {
            $_.FullName -notmatch '[/\\](bin|obj)([/\\]|$)' -and
            $_.FullName -notmatch '[/\\]Logs([/\\]|$)'
        } |
        ForEach-Object {
            $relativePath = [System.IO.Path]::GetRelativePath($Root, $_.FullName)
            Convert-ToManifestPath $relativePath
        } |
        Sort-Object
}

$resolvedScaffoldRoot = Resolve-RepositoryPath $ScaffoldRoot
$resolvedManifestPath = Resolve-RepositoryPath $ManifestPath

if (-not (Test-Path -LiteralPath $resolvedScaffoldRoot -PathType Container)) {
    Write-Error "Scaffold root was not found: $ScaffoldRoot"
    exit 1
}

$scaffoldFiles = @(Get-ScaffoldFiles $resolvedScaffoldRoot)
$scaffoldDirectories = @(Get-ScaffoldDirectories $resolvedScaffoldRoot)

# Never record a local key ring as approved scaffold content, even during regeneration.
if ($scaffoldDirectories -match '(^|/)DataProtection-Keys(/|$)') {
    throw 'Data Protection key directories are not permitted in a pristine scaffold.'
}

if ($Generate) {
    $templateName = Split-Path -Leaf $resolvedScaffoldRoot
    $manifest = [ordered]@{
        '$schema' = './scaffold-manifest.schema.json'
        description = 'Approved default consumer scaffold surface for dotnet new netcoreapp-template.'
        templateName = $templateName
        expectedFiles = $scaffoldFiles
        expectedDirectories = $scaffoldDirectories
        allowedFilePatterns = @()
        forbiddenPaths = @(
            '.github',
            '.template.config',
            '.template.content',
            'artifacts',
            'docs',
            'eng',
            'examples',
            'AGENTS.md',
            'CHANGELOG.md',
            'CITATION.cff',
            'CODE_OF_CONDUCT.md',
            'COMMUNITY_STANDARDS.md',
            'CONTRIBUTING.md',
            'GOVERNANCE.md',
            'MAINTAINERS.md',
            'NetCoreApplicationTemplate.Template.csproj',
            'PACKAGE-README.md',
            'RELEASE.md',
            'SECURITY.md',
            'SUPPORT.md',
            'scripts',
            "src/$templateName.Web/DataProtection-Keys"
        )
        forbiddenContentPatterns = @(
            [ordered]@{
                path = 'Directory.Build.props'
                pattern = '<(ReleaseConfiguration|SolutionFile|TemplatePackageProject|TemplatePackageId|TemplateShortName|PublishedTemplatePackageVersion)\b'
                description = 'maintainer packaging properties'
            },
            [ordered]@{
                path = 'README.md'
                pattern = 'github.com/AsiBackbone/NetCoreApplicationTemplate/actions'
                description = 'repository maintainer workflow badges'
            },
            [ordered]@{
                path = 'README.md'
                pattern = 'Current release:'
                description = 'repository maintainer release block'
            },
            [ordered]@{
                path = '.env.example'
                pattern = 'PROJECTTEMPLATE_'
                description = 'unresolved uppercase project-name tokens'
            },
            [ordered]@{
                path = 'docker-compose.yml'
                pattern = 'PROJECTTEMPLATE_'
                description = 'unresolved uppercase project-name tokens'
            },
            [ordered]@{
                path = "src/$templateName.Web/Program.cs"
                pattern = 'Template\.Web application'
                description = 'unresolved bootstrap application name'
            }
        )
    }

    $manifest | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath $resolvedManifestPath -Encoding UTF8
    Write-Host "Generated scaffold manifest at $resolvedManifestPath."
    exit 0
}

if (-not (Test-Path -LiteralPath $resolvedManifestPath -PathType Leaf)) {
    Write-Error "Scaffold manifest was not found: $ManifestPath"
    exit 1
}

$manifest = Get-Content -LiteralPath $resolvedManifestPath -Raw | ConvertFrom-Json
$failures = [System.Collections.Generic.List[string]]::new()

$expectedFiles = @($manifest.expectedFiles | ForEach-Object { Convert-ToManifestPath $_ })
$expectedDirectories = @($manifest.expectedDirectories | ForEach-Object { Convert-ToManifestPath $_ })
$allowedFilePatterns = @($manifest.allowedFilePatterns | ForEach-Object { Convert-ToManifestPath $_ })
$forbiddenPaths = @($manifest.forbiddenPaths | ForEach-Object { Convert-ToManifestPath $_ })

foreach ($path in $expectedFiles) {
    if ($scaffoldFiles -notcontains $path) {
        $failures.Add("Expected scaffolded file was missing: $path")
    }
}

foreach ($path in $expectedDirectories) {
    if ($scaffoldDirectories -notcontains $path) {
        $failures.Add("Expected scaffolded directory was missing: $path")
    }
}

foreach ($path in $scaffoldFiles) {
    $isExpected = $expectedFiles -contains $path
    $isAllowedByPattern = $false

    foreach ($pattern in $allowedFilePatterns) {
        if (Test-ManifestPattern $path $pattern) {
            $isAllowedByPattern = $true
            break
        }
    }

    if (-not $isExpected -and -not $isAllowedByPattern) {
        $failures.Add("Unexpected scaffolded file was generated: $path")
    }
}

foreach ($path in $forbiddenPaths) {
    $fullPath = Join-Path $resolvedScaffoldRoot $path
    if (Test-Path -LiteralPath $fullPath) {
        $failures.Add("Maintainer-only path was scaffolded unexpectedly: $path")
    }
}

$baselineEditorConfigPath = Join-Path $repoRoot '.editorconfig'
$scaffoldEditorConfigPath = Join-Path $resolvedScaffoldRoot '.editorconfig'

if (-not (Test-Path -LiteralPath $baselineEditorConfigPath -PathType Leaf)) {
    $failures.Add('Shared baseline .editorconfig was not found at the repository root.')
}
elseif (Test-Path -LiteralPath $scaffoldEditorConfigPath -PathType Leaf) {
    $baselineEditorConfigHash = (Get-FileHash -LiteralPath $baselineEditorConfigPath -Algorithm SHA256).Hash
    $scaffoldEditorConfigHash = (Get-FileHash -LiteralPath $scaffoldEditorConfigPath -Algorithm SHA256).Hash

    if ($baselineEditorConfigHash -ne $scaffoldEditorConfigHash) {
        $failures.Add('Scaffolded .editorconfig did not match the shared repository baseline.')
    }
}

$scaffoldGlobalJsonPath = Join-Path $resolvedScaffoldRoot 'global.json'

if (Test-Path -LiteralPath $scaffoldGlobalJsonPath -PathType Leaf) {
    $scaffoldGlobalJson = Get-Content -LiteralPath $scaffoldGlobalJsonPath -Raw | ConvertFrom-Json
    $hasTestPolicy = $scaffoldGlobalJson.PSObject.Properties.Name -contains 'test'
    $hasRunnerPolicy = $hasTestPolicy -and
        $scaffoldGlobalJson.test.PSObject.Properties.Name -contains 'runner'

    if (-not $hasRunnerPolicy -or
        $scaffoldGlobalJson.test.runner -ne 'Microsoft.Testing.Platform') {
        $failures.Add(
            'Scaffolded global.json did not explicitly select Microsoft.Testing.Platform.')
    }
}

$scaffoldTestRoot = Join-Path $resolvedScaffoldRoot 'tests'
$scaffoldTestProjects = @(
    if (Test-Path -LiteralPath $scaffoldTestRoot -PathType Container) {
        Get-ChildItem -LiteralPath $scaffoldTestRoot -Filter '*.csproj' -File -Recurse
    }
)

foreach ($testProjectPath in $scaffoldTestProjects) {
    [xml]$testProject = Get-Content -LiteralPath $testProjectPath.FullName -Raw
    if ($null -eq $testProject.SelectSingleNode("//PackageReference[@Include='xunit.v3']")) {
        $relativeTestProjectPath = Convert-ToManifestPath (
            [System.IO.Path]::GetRelativePath($resolvedScaffoldRoot, $testProjectPath.FullName))
        $failures.Add(
            "Scaffolded test project '$relativeTestProjectPath' did not reference xunit.v3.")
    }
}

foreach ($solutionPath in Get-ChildItem -LiteralPath $resolvedScaffoldRoot -Filter '*.slnx' -File -Recurse) {
    [xml]$solution = Get-Content -LiteralPath $solutionPath.FullName -Raw

    foreach ($item in $solution.SelectNodes('//File[@Path] | //Project[@Path]')) {
        $referencedPath = Join-Path $solutionPath.DirectoryName $item.Path
        if (-not (Test-Path -LiteralPath $referencedPath -PathType Leaf)) {
            $relativeSolutionPath = Convert-ToManifestPath (
                [System.IO.Path]::GetRelativePath($resolvedScaffoldRoot, $solutionPath.FullName))
            $relativeReferencedPath = Convert-ToManifestPath $item.Path
            $failures.Add(
                "Scaffolded solution '$relativeSolutionPath' references a missing file: $relativeReferencedPath")
        }
    }
}

foreach ($check in @($manifest.forbiddenContentPatterns)) {
    $relativePath = Convert-ToManifestPath $check.path
    $fullPath = Join-Path $resolvedScaffoldRoot $relativePath

    if (-not (Test-Path -LiteralPath $fullPath -PathType Leaf)) {
        $failures.Add("Forbidden content check file was not found: $relativePath")
        continue
    }

    $content = Get-Content -LiteralPath $fullPath -Raw
    if ($content -match $check.pattern) {
        $failures.Add("Forbidden content '$($check.description)' was found in $relativePath.")
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'Scaffold manifest validation failed.'
    foreach ($failure in $failures) {
        Write-Host "::error::$failure"
        Write-Host "- $failure"
    }

    Write-Host ''
    Write-Host 'To intentionally update the manifest, generate a fresh scaffold from the packed template package and run:'
    Write-Host "./eng/Validate-ScaffoldManifest.ps1 -ScaffoldRoot '<generated-project-root>' -Generate"
    exit 1
}

Write-Host "Scaffold manifest validation passed for $resolvedScaffoldRoot."
