#requires -Version 7.4
<#
.SYNOPSIS
Compares the applications that two versions of the template package generate.

.DESCRIPTION
Generates one application from each package with the same name and options, compares the two, and writes a Markdown
report and, on request, a Git patch. Everything is generated in a temporary directory with its own template hives, SDK
home, NuGet folders and Git repository. The caller's installed templates, Git repositories and working tree are not
read from or written to. The only output is the report directory.

Exit code 0 means the comparison completed, whether or not the versions differ. Any failure returns a nonzero exit
code and writes no report.

.PARAMETER Original
The older package: an exact version published on NuGet.org, or the path of a .nupkg file.

.PARAMETER Candidate
The newer package, in the same form as Original.

.PARAMETER OutputRoot
Directory for report.md and template.patch. Existing results are never overwritten. The default is a new directory
under artifacts/template-comparison, which Git ignores.

.PARAMETER Patch
Also writes template.patch, which turns the original scaffold into the candidate. It is empty when nothing changed.

.EXAMPLE
./eng/Compare-TemplateVersions.ps1 -Original 2.11.15 -Candidate 2.11.17 -Patch

.EXAMPLE
./eng/Compare-TemplateVersions.ps1 -Original 2.11.17 -Candidate ./artifacts/template-package/NetCoreApplicationTemplate.3.0.0.nupkg -AuthProvider none -DbProvider sqlserver
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$Original,

    [Parameter(Mandatory = $true)]
    [string]$Candidate,

    [string]$Name = 'ContosoSecurityPortal',

    [string]$AuthProvider = 'cookie',

    [string]$DbProvider = 'sqlite',

    [string]$OutputRoot,

    [switch]$Patch
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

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

function Set-ProcessEnvironment {
    param([Parameter(Mandatory = $true)][hashtable]$Values)

    foreach ($variable in $Values.GetEnumerator()) {
        # PowerShell passes $null to a string parameter as '', which would set an empty variable instead of removing it.
        $value = if ($null -eq $variable.Value) { [NullString]::Value } else { $variable.Value }
        [Environment]::SetEnvironmentVariable($variable.Key, $value, 'Process')
    }
}

function Assert-ComparisonOptions {
    # Dotted names need separate handling by the template; see docs/articles/template-packaging.md.
    if ($Name -cnotmatch '\A[A-Za-z_][A-Za-z0-9_]*\z') {
        throw "Application name '$Name' must be a simple C# identifier, such as ContosoSecurityPortal."
    }

    $matrix = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'template-option-matrix.json') -Raw | ConvertFrom-Json
    $supported = @($matrix.combinations | ForEach-Object { "$($_.authProvider) + $($_.dbProvider)" })
    if ("$AuthProvider + $DbProvider" -cnotin $supported) {
        throw "Unsupported option combination '$AuthProvider + $DbProvider'. Supported: $($supported -join ', ')."
    }
}

function Get-PackageIdentity {
    param([Parameter(Mandatory = $true)][string]$Path)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $nuspecEntries = @($archive.Entries | Where-Object { $_.FullName -match '^[^/]+\.nuspec$' })
        if ($nuspecEntries.Count -ne 1) {
            throw "Expected one nuspec in '$Path'; found $($nuspecEntries.Count)."
        }

        $reader = [System.IO.StreamReader]::new($nuspecEntries[0].Open())
        try { $nuspec = [xml]$reader.ReadToEnd() }
        finally { $reader.Dispose() }

        [pscustomobject]@{
            Id      = [string]$nuspec.package.metadata.id
            Version = [string]$nuspec.package.metadata.version
        }
    }
    finally {
        $archive.Dispose()
    }
}

function Get-TemplatePackage {
    # Copies or downloads a package into the workspace and checks that it is the expected template package.
    param(
        [Parameter(Mandatory = $true)][string]$Reference,
        [Parameter(Mandatory = $true)][string]$Directory
    )

    New-Item -ItemType Directory -Path $Directory | Out-Null
    $contentHash = $null
    if ($Reference -match '\.nupkg$') {
        $packagePath = Join-Path $Directory ([System.IO.Path]::GetFileName($Reference))
        Copy-Item -LiteralPath $Reference -Destination $packagePath
        $source = 'Local package file'
    }
    elseif ($Reference -match '\A\d+\.\d+\.\d+(-[0-9A-Za-z.-]+)?\z') {
        Invoke-Native dotnet @('package', 'download', "$packageId@$Reference", '--output', $Directory, '--configfile', $nugetConfig) | Out-Null
        $packages = @(Get-ChildItem -LiteralPath $Directory -Filter '*.nupkg' -File -Recurse)
        if ($packages.Count -ne 1) {
            throw "Expected one downloaded package for version $Reference; found $($packages.Count)."
        }

        $packagePath = $packages[0].FullName
        Invoke-Native dotnet @('nuget', 'verify', '--all', $packagePath, '--configfile', $nugetConfig) | Out-Null
        $metadata = Get-Content -LiteralPath (Join-Path $packages[0].DirectoryName '.nupkg.metadata') -Raw | ConvertFrom-Json
        $contentHash = [string]$metadata.contentHash
        $source = 'NuGet.org, signature verified'
    }
    else {
        throw "'$Reference' is neither an exact package version nor a .nupkg file."
    }

    $identity = Get-PackageIdentity -Path $packagePath
    if ($identity.Id -ne $packageId) {
        throw "Expected package '$packageId' but '$Reference' contains '$($identity.Id)'."
    }

    [pscustomobject]@{
        Path        = $packagePath
        Version     = $identity.Version
        Source      = $source
        Sha256      = (Get-FileHash -LiteralPath $packagePath -Algorithm SHA256).Hash.ToLowerInvariant()
        ContentHash = $contentHash
    }
}

function Get-ScaffoldTree {
    # Stores a scaffold in the comparison repository and returns its tree ID. Git applies the scaffold's own
    # .gitattributes, so line endings are normalized. This is the comparison rule in docs/articles/baseline-branch.md.
    param([Parameter(Mandatory = $true)][string]$Directory)

    $env:GIT_INDEX_FILE = Join-Path $workspace "index-$([guid]::NewGuid().ToString('N'))"
    try {
        Invoke-Native git @("--git-dir=$gitDirectory", "--work-tree=$Directory", '-C', $Directory, 'add', '--all', '--force') | Out-Null
        Invoke-Native git @("--git-dir=$gitDirectory", 'write-tree')
    }
    finally {
        $env:GIT_INDEX_FILE = $null
    }
}

function New-Scaffold {
    # Generates the application twice from an isolated hive. A template whose output varies between runs would fill the
    # comparison with noise, so the two results must match.
    param(
        [Parameter(Mandatory = $true)][object]$Package,
        [Parameter(Mandatory = $true)][string]$Label
    )

    $hive = Join-Path $workspace "$Label-hive"
    Invoke-Native dotnet @('new', 'install', $Package.Path, '--debug:custom-hive', $hive) | Out-Null

    $roots = foreach ($run in @($Label, "$Label-repeat")) {
        # The option validator reads the application name from the directory name.
        $root = Join-Path $workspace "$run/$Name"
        Invoke-Native dotnet @(
            'new', $templateShortName,
            '--name', $Name,
            '--output', $root,
            "--authProvider=$AuthProvider",
            "--dbProvider=$DbProvider",
            '--skipRestore=true',
            '--no-update-check',
            '--debug:custom-hive', $hive
        ) | Out-Null
        $root
    }

    $trees = @($roots | ForEach-Object { Get-ScaffoldTree -Directory $_ })
    if ($trees[0] -cne $trees[1]) {
        $changed = Invoke-Native git @("--git-dir=$gitDirectory", 'diff', '--name-only', $trees[0], $trees[1])
        throw "Version $($Package.Version) generated different output for the same inputs: $($changed -join ', ')."
    }

    Invoke-Validator 'Assert-TemplateOptionScaffold.ps1' @(
        '-ScaffoldRoot', $roots[0], '-AuthProvider', $AuthProvider, '-DbProvider', $DbProvider)

    [pscustomobject]@{ Root = $roots[0]; Tree = $trees[0] }
}

function Invoke-Validator {
    param(
        [Parameter(Mandatory = $true)][string]$ScriptName,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    Invoke-Native pwsh (@('-NoProfile', '-NonInteractive', '-File', (Join-Path $PSScriptRoot $ScriptName)) + $Arguments) | Out-Null
}

function Get-FileCategory {
    param([Parameter(Mandatory = $true)][string]$Path)

    $fileName = $Path.Split('/')[-1]
    switch -Regex ($fileName) {
        '^(Directory\.Packages\.props|packages\.lock\.json|global\.json)$' { return 'Dependencies' }
        '^(appsettings.*\.json|launchSettings\.json|Directory\.Build\.props|nuget\.config|Dockerfile|docker-compose.*\.ya?ml)$' { return 'Configuration' }
        '^\.(env.*|editorconfig|gitattributes|gitignore|dockerignore)$' { return 'Configuration' }
        '\.(csproj|slnx|props|targets)$' { return 'Project' }
    }

    switch -Regex ($Path) {
        '^src/' { return 'Source' }
        '^tests/' { return 'Tests' }
    }

    'Other'
}

function Get-ChangedFiles {
    # Renames are reported as a deletion and an addition so that neither side is hidden.
    $common = @('--no-renames', '--no-ext-diff', '-z', $originalScaffold.Tree, $candidateScaffold.Tree)
    $statusFields = @((Invoke-Native git (@("--git-dir=$gitDirectory", 'diff', '--name-status') + $common)) -join "`n" -split "`0")
    $countRecords = @((Invoke-Native git (@("--git-dir=$gitDirectory", 'diff', '--numstat') + $common)) -join "`n" -split "`0")

    $counts = @{}
    foreach ($record in $countRecords | Where-Object { $_ }) {
        $added, $deleted, $path = $record -split "`t", 3
        $counts[$path] = if ($added -eq '-') { 'binary' } else { "+$added -$deleted" }
    }

    for ($i = 0; $i + 1 -lt $statusFields.Count; $i += 2) {
        $path = $statusFields[$i + 1]
        [pscustomobject]@{
            Status   = switch ($statusFields[$i]) { 'A' { 'Added' } 'D' { 'Deleted' } default { 'Edited' } }
            Category = Get-FileCategory -Path $path
            Lines    = $counts[$path]
            Path     = $path
        }
    }
}

function Add-Value {
    # Repeated keys, such as a package version set once per target framework, keep every value.
    param([hashtable]$Values, [string]$Key, [string]$Value)

    if (-not $Values.ContainsKey($Key)) {
        $Values[$Key] = $Value
    }
    elseif ($Value -cnotin ($Values[$Key] -split '; ')) {
        $Values[$Key] = (@($Values[$Key] -split '; ') + $Value | Sort-Object) -join '; '
    }
}

function Get-DependencyValues {
    # Keys are "<source>|<dependency>".
    param([Parameter(Mandatory = $true)][string]$Root)

    $values = [hashtable]::new([StringComparer]::Ordinal)
    foreach ($file in Get-ChildItem -LiteralPath $Root -File -Recurse -Force) {
        $path = [System.IO.Path]::GetRelativePath($Root, $file.FullName).Replace('\', '/')
        if ($file.Extension -in '.csproj', '.props', '.targets') {
            $xml = [xml](Get-Content -LiteralPath $file.FullName -Raw)
            foreach ($node in $xml.SelectNodes('//PackageVersion[@Include] | //GlobalPackageReference[@Include] | //PackageReference[@Include]')) {
                $version = $node.GetAttribute('Version')
                Add-Value $values "$path|$($node.GetAttribute('Include'))" $(if ($version) { $version } else { 'referenced' })
            }
        }
        elseif ($file.Name -eq 'packages.lock.json') {
            # Direct and centrally pinned packages are already reported from the files that declare them.
            $lock = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
            foreach ($framework in $lock.dependencies.Values) {
                foreach ($package in $framework.GetEnumerator()) {
                    if ($package.Value.type -eq 'Transitive') {
                        Add-Value $values "packages.lock.json (transitive)|$($package.Key)" $package.Value.resolved
                    }
                }
            }
        }
        elseif ($file.Name -eq 'global.json') {
            $global = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
            if ($global.ContainsKey('sdk')) {
                Add-Value $values "$path|.NET SDK" ([string]$global.sdk.version)
            }
        }
        elseif ($file.Name -eq 'Dockerfile') {
            foreach ($line in Get-Content -LiteralPath $file.FullName) {
                # A tag or digest separates the image name from its version. A bare name refers to an earlier stage.
                if ($line -match '^\s*FROM\s+(?:--\S+\s+)*(?<image>[^\s:@]+(?::\d+/[^\s:@]+)?)(?<version>[:@]\S+)') {
                    Add-Value $values "$path|$($Matches.image)" $Matches.version.TrimStart(':', '@')
                }
            }
        }
    }

    $values
}

function Add-JsonValues {
    param([hashtable]$Values, [System.Text.Json.JsonElement]$Element, [string]$Key)

    if ($Element.ValueKind -eq 'Object' -and $Element.EnumerateObject().MoveNext()) {
        foreach ($property in $Element.EnumerateObject()) {
            Add-JsonValues $Values $property.Value $(if ($Key) { "${Key}:$($property.Name)" } else { $property.Name })
        }
    }
    elseif ($Element.ValueKind -eq 'Array' -and $Element.GetArrayLength() -gt 0) {
        $index = 0
        foreach ($item in $Element.EnumerateArray()) {
            Add-JsonValues $Values $item "${Key}:$index"
            $index++
        }
    }
    else {
        $Values[$Key] = $Element.GetRawText()
    }
}

function Get-ConfigurationValues {
    # Returns an empty table for formats that are reported as a whole file.
    param([Parameter(Mandatory = $true)][string]$Path)

    $values = [hashtable]::new([StringComparer]::Ordinal)
    switch -Regex ([System.IO.Path]::GetFileName($Path)) {
        '^(appsettings.*|launchSettings)\.json$' {
            $options = [System.Text.Json.JsonDocumentOptions]@{ CommentHandling = 'Skip'; AllowTrailingCommas = $true }
            $document = [System.Text.Json.JsonDocument]::Parse((Get-Content -LiteralPath $Path -Raw), $options)
            try { Add-JsonValues $values $document.RootElement '' }
            finally { $document.Dispose() }
        }
        '\.(csproj|props|targets)$' {
            $xml = [xml](Get-Content -LiteralPath $Path -Raw)
            foreach ($node in $xml.SelectNodes('//PropertyGroup/*')) {
                Add-Value $values $node.LocalName $node.InnerText.Trim()
            }
        }
        '^\.env' {
            foreach ($line in Get-Content -LiteralPath $Path) {
                if ($line -match '^\s*(?<key>[^#=\s]+)\s*=(?<value>.*)$') {
                    $values[$Matches.key] = $Matches.value.Trim()
                }
            }
        }
    }

    $values
}

function Compare-Values {
    param([hashtable]$Before, [hashtable]$After)

    foreach ($key in @($Before.Keys) + @($After.Keys) | Sort-Object -Unique -CaseSensitive) {
        if (-not $Before.ContainsKey($key) -or -not $After.ContainsKey($key) -or $Before[$key] -cne $After[$key]) {
            [pscustomobject]@{ Key = $key; Before = $Before[$key]; After = $After[$key] }
        }
    }
}

function Get-DependencyChanges {
    foreach ($change in Compare-Values (Get-DependencyValues $originalScaffold.Root) (Get-DependencyValues $candidateScaffold.Root)) {
        $source, $dependency = $change.Key -split '\|', 2
        [pscustomobject]@{ Name = $dependency; Source = $source; Before = $change.Before; After = $change.After }
    }
}

function Get-ConfigurationChanges {
    foreach ($file in $changedFiles | Where-Object { $_.Category -in 'Configuration', 'Project' }) {
        $changes = @()
        if ($file.Status -eq 'Edited') {
            $changes = @(Compare-Values `
                    (Get-ConfigurationValues (Join-Path $originalScaffold.Root $file.Path)) `
                    (Get-ConfigurationValues (Join-Path $candidateScaffold.Root $file.Path)))
        }

        foreach ($change in $changes) {
            [pscustomobject]@{ Name = $change.Key; Source = $file.Path; Before = $change.Before; After = $change.After }
        }

        if ($changes.Count -eq 0 -and $file.Category -eq 'Configuration') {
            [pscustomobject]@{
                Name   = $null
                Source = $file.Path
                Before = if ($file.Status -eq 'Added') { $null } else { 'present' }
                After  = if ($file.Status -eq 'Deleted') { $null } else { $file.Status.ToLowerInvariant() }
            }
        }
    }
}

function Format-Code {
    param([AllowNull()][AllowEmptyString()][object]$Value)

    if ($null -eq $Value) { return '*absent*' }
    $text = ([string]$Value) -replace '\s+', ' '
    if ([string]::IsNullOrWhiteSpace($text)) { return '*empty*' }
    $text = $text.Replace('|', '\|')
    if ($text.Contains('`')) { return "`````` $text ``````" }
    "``$text``"
}

function Get-ChangeTable {
    param([string]$NameHeader, [object[]]$Changes)

    "| $NameHeader | File | Original | Candidate |"
    '|:---|:---|:---|:---|'
    foreach ($change in $Changes) {
        $label = if ($null -eq $change.Name) { '*whole file*' } else { Format-Code $change.Name }
        "| $label | $(Format-Code $change.Source) | $(Format-Code $change.Before) | $(Format-Code $change.After) |"
    }
}

function Get-Report {
    '# Template comparison'
    ''
    "``$packageId`` $($originalPackage.Version) to $($candidatePackage.Version), generated with the same name and options."
    ''
    '## Inputs'
    ''
    '| Input | Original | Candidate |'
    '|:---|:---|:---|'
    "| Version | $(Format-Code $originalPackage.Version) | $(Format-Code $candidatePackage.Version) |"
    "| Source | $($originalPackage.Source) | $($candidatePackage.Source) |"
    "| File SHA-256 | $(Format-Code $originalPackage.Sha256) | $(Format-Code $candidatePackage.Sha256) |"
    if ($originalPackage.ContentHash -or $candidatePackage.ContentHash) {
        $hashes = foreach ($package in $originalPackage, $candidatePackage) {
            if ($package.ContentHash) { Format-Code $package.ContentHash } else { 'Not recorded for local files' }
        }
        "| NuGet content hash | $($hashes -join ' | ') |"
    }
    "| Scaffold tree | $(Format-Code $originalScaffold.Tree) | $(Format-Code $candidateScaffold.Tree) |"
    ''
    "- Application name: ``$Name``"
    "- Options: ``--authProvider $AuthProvider --dbProvider $DbProvider``"
    "- .NET SDK: ``$sdkVersion``"
    "- Scaffold manifest: $manifestResult"
    ''
    '## Summary'
    ''
    if ($changedFiles.Count -eq 0) {
        'No differences. Both packages generate the same application.'
        return
    }

    '| Added files | Deleted files | Edited files | Dependency changes | Configuration changes |'
    '|---:|---:|---:|---:|---:|'
    $fileCounts = foreach ($status in 'Added', 'Deleted', 'Edited') { @($changedFiles | Where-Object Status -EQ $status).Count }
    "| $($fileCounts -join ' | ') | $($dependencyChanges.Count) | $($configurationChanges.Count) |"
    ''
    'Line endings are normalized with each scaffold''s own `.gitattributes`. A renamed file is listed as deleted and added.'
    ''
    '## Files'
    ''
    '| Change | Category | Lines | Path |'
    '|:---|:---|:---|:---|'
    foreach ($file in $changedFiles) {
        "| $($file.Status) | $($file.Category) | $($file.Lines) | $(Format-Code $file.Path) |"
    }
    ''
    '## Dependency changes'
    ''
    if ($dependencyChanges.Count -gt 0) { Get-ChangeTable 'Dependency' $dependencyChanges }
    else { 'No package, SDK, or container image versions changed.' }
    ''
    '## Configuration changes'
    ''
    if ($configurationChanges.Count -gt 0) { Get-ChangeTable 'Setting' $configurationChanges }
    else { 'No configuration files or project properties changed.' }
}

Assert-ComparisonOptions

$buildProperties = [xml](Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Raw)
$packageId = [string]$buildProperties.SelectSingleNode('//TemplatePackageId').InnerText
$templateShortName = [string]$buildProperties.SelectSingleNode('//TemplateShortName').InnerText

# Resolve caller-relative paths before the working directory changes.
$packageReferences = foreach ($reference in $Original, $Candidate) {
    if ($reference -match '\.nupkg$') { (Resolve-Path -LiteralPath $reference).Path } else { $reference }
}

$runId = [guid]::NewGuid().ToString('N').Substring(0, 8)
$OutputRoot = if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    Join-Path $repositoryRoot "artifacts/template-comparison/$runId"
}
else {
    $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputRoot)
}
$reportPath = Join-Path $OutputRoot 'report.md'
$patchPath = Join-Path $OutputRoot 'template.patch'
foreach ($path in $reportPath, $patchPath) {
    if (Test-Path -LiteralPath $path) {
        throw "'$path' already exists. Choose another -OutputRoot."
    }
}

# A short path outside the repository: Windows path limits apply, and the repository's global.json must not.
$workspace = Join-Path ([System.IO.Path]::GetTempPath()) "nc-$runId"
$gitDirectory = Join-Path $workspace 'compare.git'
$nugetConfig = Join-Path $workspace 'nuget.config'
$gitConfig = Join-Path $workspace 'gitconfig'
$gitAttributes = Join-Path $workspace 'gitattributes'

$environment = @{
    # The SDK's first run in a new home would otherwise create a development certificate and change the user's PATH.
    DOTNET_CLI_HOME                    = Join-Path $workspace 'home'
    DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    DOTNET_ADD_GLOBAL_TOOLS_TO_PATH    = 'false'
    DOTNET_NOLOGO                      = 'true'
    DOTNET_CLI_UI_LANGUAGE             = 'en'
    NUGET_PACKAGES                     = Join-Path $workspace 'nuget/packages'
    NUGET_HTTP_CACHE_PATH              = Join-Path $workspace 'nuget/http'
    NUGET_PLUGINS_CACHE_PATH           = Join-Path $workspace 'nuget/plugins'
    NUGET_SCRATCH                      = Join-Path $workspace 'nuget/scratch'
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

$locationPushed = $false
# A collision must fail before cleanup takes ownership of the directory.
New-Item -ItemType Directory -Path $workspace | Out-Null
try {
    Set-Content -LiteralPath $gitAttributes -Value ''
    Set-Content -LiteralPath $gitConfig -Value @"
[core]
    attributesFile = "$($gitAttributes.Replace('\', '/'))"
    autocrlf = false
    safecrlf = false
    longpaths = true
    quotePath = false
"@
    Set-Content -LiteralPath $nugetConfig -Value @'
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <packageSources>
    <clear />
    <add key="nuget.org" value="https://api.nuget.org/v3/index.json" />
  </packageSources>
  <packageSourceMapping>
    <clear />
  </packageSourceMapping>
  <disabledPackageSources>
    <clear />
  </disabledPackageSources>
</configuration>
'@

    Set-ProcessEnvironment $environment
    Push-Location -LiteralPath $workspace
    $locationPushed = $true

    $sdkVersion = Invoke-Native dotnet @('--version')
    Invoke-Native git @('init', '--quiet', '--bare', $gitDirectory) | Out-Null

    $originalPackage = Get-TemplatePackage -Reference $packageReferences[0] -Directory (Join-Path $workspace 'original-package')
    $candidatePackage = Get-TemplatePackage -Reference $packageReferences[1] -Directory (Join-Path $workspace 'candidate-package')

    Write-Host "Comparing $packageId $($originalPackage.Version) with $($candidatePackage.Version) ($AuthProvider + $DbProvider)."
    $originalScaffold = New-Scaffold -Package $originalPackage -Label 'original'
    $candidateScaffold = New-Scaffold -Package $candidatePackage -Label 'candidate'

    # The manifest describes this checkout's version and the name recorded in it, so it cannot judge anything else.
    $manifest = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'scaffold-manifest.default.json') -Raw | ConvertFrom-Json
    $checkoutVersion = [string]$buildProperties.SelectSingleNode('//VersionPrefix').InnerText
    if ($candidatePackage.Version -eq $checkoutVersion -and $Name -ceq $manifest.templateName) {
        Invoke-Validator 'Validate-ScaffoldManifest.ps1' @('-ScaffoldRoot', $candidateScaffold.Root)
        $manifestResult = 'candidate passed'
    }
    else {
        $manifestResult = "not checked; it applies only to version $checkoutVersion generated as ``$($manifest.templateName)``"
    }

    $changedFiles = @(Get-ChangedFiles)
    $dependencyChanges = @(Get-DependencyChanges)
    $configurationChanges = @(Get-ConfigurationChanges)
    $report = @(Get-Report) -join "`n"

    # Git writes the patch itself because PowerShell would re-encode it.
    $workspacePatch = Join-Path $workspace 'template.patch'
    if ($Patch) {
        Invoke-Native git @(
            "--git-dir=$gitDirectory", 'diff', '--binary', '--full-index', '--no-renames', '--no-ext-diff', '--no-textconv',
            "--output=$workspacePatch", $originalScaffold.Tree, $candidateScaffold.Tree) | Out-Null
    }

    New-Item -ItemType Directory -Path $OutputRoot -Force | Out-Null
    # Another comparison may have published results since the initial check.
    $workspaceReport = Join-Path $workspace 'report.md'
    Set-Content -LiteralPath $workspaceReport -Value $report -Encoding utf8
    if ($Patch) { [IO.File]::Copy($workspacePatch, $patchPath, $false) }
    [IO.File]::Copy($workspaceReport, $reportPath, $false)

    Write-Host "$($changedFiles.Count) file(s) differ. Report: $reportPath"
    if ($Patch) { Write-Host "Patch: $patchPath" }
}
finally {
    if ($locationPushed) { Pop-Location }
    Set-ProcessEnvironment $savedEnvironment
    if (Test-Path -LiteralPath $workspace) {
        Remove-Item -LiteralPath $workspace -Recurse -Force -ErrorAction Continue
    }
}
