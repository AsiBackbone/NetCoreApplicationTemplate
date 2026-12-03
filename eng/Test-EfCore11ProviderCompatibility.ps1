#requires -Version 7.0
[CmdletBinding()]
param(
    [switch]$IncludeLiveSqlServer,
    [string]$WorkspaceRoot = ([System.IO.Path]::GetTempPath())
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$solution = 'NetCoreApplicationTemplate.slnx'
# Match the approved scaffold manifest and CI project name.
$name = 'ContosoSecurityPortal'
$runId = [guid]::NewGuid().ToString('N')
$runRoot = Join-Path $repo "artifacts/efcore11-provider-validation/$runId"
# Build outside the repository to avoid deep Windows intermediate paths and inherited repository files.
$workspaceParent = (Resolve-Path -LiteralPath $WorkspaceRoot).Path
$workspace = Join-Path $workspaceParent "n742-$($runId.Substring(0, 8))"
$hive = Join-Path $workspace 'h'
$packageDir = Join-Path $workspace 'p'
$toolDir = Join-Path $workspace 't'
$fixture = Join-Path $repo 'contracts/audit-completion/v1/audit-completion-vectors.json'
$originalHash = (Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash
$environmentNames = @('NCAT_UPDATE_CONTRACT_VECTORS', 'NCAT742_STAGE', 'NCAT742_SETTINGS')
$savedEnvironment = @{}
foreach ($key in $environmentNames) {
    $savedEnvironment[$key] = [Environment]::GetEnvironmentVariable($key, 'Process')
}

function Invoke-Dotnet {
    param([Parameter(Mandatory)][string[]]$Arguments)
    & dotnet @Arguments
    if ($LASTEXITCODE -ne 0) { throw "dotnet $($Arguments[0]) failed with exit code $LASTEXITCODE." }
}

function Invoke-Validator {
    param([Parameter(Mandatory)][string]$ScriptName, [string[]]$Arguments = @())
    # Some existing validators report failure via exit 1 rather than throwing.
    # Run in a child process so an explicit exit is captured, not ignored.
    $scriptPath = Join-Path $PSScriptRoot $ScriptName
    & pwsh -NoProfile -NonInteractive -File $scriptPath @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$ScriptName failed with exit code $LASTEXITCODE." }
}

function Save-Inventory {
    param([string]$Name, [string]$Pattern, [string[]]$Paths)
    $matches = @(& git grep -I -n -E -e $Pattern -- @Paths)
    if ($LASTEXITCODE -gt 1) { throw "git grep failed for $Name." }
    $output = Join-Path $runRoot "$Name.txt"
    if ($matches.Count -eq 0) {
        Set-Content -LiteralPath $output -Value 'No matching tracked source text.'
    } else {
        Set-Content -LiteralPath $output -Value $matches
    }
    Write-Host "Source inventory: $output"
}

function Assert-DependencyGraph {
    $central = [xml](Get-Content -LiteralPath (Join-Path $repo 'Directory.Packages.props') -Raw)
    $pins = @{}
    foreach ($item in $central.SelectNodes('//PackageVersion')) { $pins[[string]$item.Include] = [string]$item.Version }
    $efVersion = $pins['Microsoft.EntityFrameworkCore.SqlServer']
    $pkcsVersion = $pins['System.Security.Cryptography.Pkcs']
    if ($efVersion -notmatch '^11\.' -or $pkcsVersion -notmatch '^11\.') {
        throw 'Expected the release/3.0.0 EF Core and Pkcs major version 11 baseline.'
    }
    $evidence = @()
    $sqlClientVersion = $null
    foreach ($project in @('src/ProjectTemplate.Infrastructure', 'src/ProjectTemplate.Web', 'tests/ProjectTemplate.Web.Tests')) {
        $lock = Get-Content -LiteralPath (Join-Path $repo "$project/packages.lock.json") -Raw | ConvertFrom-Json -AsHashtable
        $graph = $lock.dependencies['net11.0']
        if ($null -eq $graph -or $graph['Microsoft.EntityFrameworkCore.SqlServer'].resolved -ne $efVersion) {
            throw "Unexpected SQL Server EF Core dependency in $project."
        }
        $resolved = [string]$graph['Microsoft.Data.SqlClient'].resolved
        if ($resolved -notmatch '^7\.' -or ($null -ne $sqlClientVersion -and $resolved -ne $sqlClientVersion)) {
            throw "Unexpected or inconsistent SqlClient version in $project."
        }
        $sqlClientVersion = $resolved
        if ($graph.Contains('Microsoft.Data.SqlClient.Extensions.Azure')) {
            throw "Unexpected opt-in Azure authentication extension in $project; review the baseline."
        }
        $resolvedPkcs = 'not present in this lock graph'
        if ($graph.Contains('System.Security.Cryptography.Pkcs')) {
            $resolvedPkcs = [string]$graph['System.Security.Cryptography.Pkcs'].resolved
            if ($resolvedPkcs -ne $pkcsVersion) { throw "Pkcs pin mismatch in $project." }
        } elseif ($project -ne 'src/ProjectTemplate.Web') {
            throw "Expected Pkcs pin in $project."
        }
        $evidence += [ordered]@{ project = $project; efCore = $efVersion; sqlClient = $resolved; pkcs = $resolvedPkcs; azureExtension = $false }
    }
    foreach ($path in @('nuget.config', '.template.content/nuget.config')) {
        $config = [xml](Get-Content -LiteralPath (Join-Path $repo $path) -Raw)
        $feeds = @($config.SelectNodes('/configuration/packageSources/add'))
        $mappings = @($config.SelectNodes('/configuration/packageSourceMapping/packageSource'))
        if ($feeds.Count -ne 1 -or $feeds[0].key -ne 'nuget.org' -or $feeds[0].value -ne 'https://api.nuget.org/v3/index.json' -or
            $mappings.Count -ne 1 -or $mappings[0].key -ne 'nuget.org' -or
            $null -eq $config.SelectSingleNode('/configuration/packageSourceMapping/packageSource/package[@pattern="*"]')) {
            throw "Package source mapping requires review: $path."
        }
    }
    $evidence | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $runRoot 'dependency-graph.json')
    Write-Host "Resolved SQL Server provider $efVersion; SqlClient $sqlClientVersion; Pkcs pin $pkcsVersion."
}

function Invoke-ScaffoldTests {
    param([string]$Root, [string]$Stage)
    $env:NCAT742_STAGE = $Stage
    $env:NCAT742_SETTINGS = Join-Path $Root "src/$name.Web/appsettings.json"
    Push-Location $Root
    try {
        Invoke-Dotnet -Arguments @('build', "$name.slnx", '--configuration', 'Release', '--no-restore')
        Invoke-Dotnet -Arguments @('test', '--solution', "$name.slnx", '--configuration', 'Release', '--no-build', '--no-restore')
    } finally { Pop-Location }
}

if ($IncludeLiveSqlServer -and [string]::IsNullOrWhiteSpace($env:NCAT742_SQLSERVER_CONNECTION_STRING)) {
    throw 'Set NCAT742_SQLSERVER_CONNECTION_STRING in the process environment to a dedicated empty NCAT742_ database first.'
}

New-Item -ItemType Directory -Path $runRoot, $workspace | Out-Null
New-Item -ItemType Directory -Path $packageDir, $hive | Out-Null
Set-Content -LiteralPath (Join-Path $runRoot 'workspace.txt') -Value $workspace
Write-Host "Generated scaffold workspace: $workspace"
Push-Location $repo
try {
    $env:NCAT_UPDATE_CONTRACT_VECTORS = 'false'
    & git rev-parse HEAD | Set-Content -LiteralPath (Join-Path $runRoot 'commit.txt')
    if ($LASTEXITCODE -ne 0) { throw 'Unable to record the checked-out commit.' }
    Save-Inventory -Name 'migration-inventory' -Pattern 'Migrate(Async)?[[:space:]]*\(|IMigrator|database update|MigrationsNotFound|ConfigureWarnings' -Paths @('src','tests','docs','.template.content')
    Save-Inventory -Name 'query-inventory' -Pattern 'AsSplitQuery|UseQuerySplittingBehavior|QuerySplittingBehavior|DbQueryConcurrencyException|\.Include[[:space:]]*\(|\.ThenInclude[[:space:]]*\(' -Paths @('src','tests','docs','.template.content')
    $productionSplitQueries = @(& git grep -I -n -E 'AsSplitQuery|UseQuerySplittingBehavior|QuerySplittingBehavior\.SplitQuery' -- src)
    if ($LASTEXITCODE -gt 1) { throw 'Split-query inventory failed.' }
    if ($productionSplitQueries.Count -ne 0) {
        throw 'Production split-query usage found. Review query-inventory.txt and add a targeted concurrency reproduction before approval.'
    }
    Assert-DependencyGraph
    Invoke-Validator -ScriptName 'Test-TemplateOptionMatrix.ps1'
    Invoke-Dotnet -Arguments @('restore', $solution, '--locked-mode')
    Invoke-Dotnet -Arguments @('build', $solution, '--configuration', 'Release', '--no-restore')
    Invoke-Dotnet -Arguments @('test', '--solution', $solution, '--configuration', 'Release', '--no-build', '--no-restore')
    if ((Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash -ne $originalHash) { throw 'Published contract vector bytes changed.' }

    Invoke-Dotnet -Arguments @('pack', './eng/NetCoreApplicationTemplate.Template.csproj', '--configuration', 'Release', '--output', $packageDir)
    $packages = @(Get-ChildItem -LiteralPath $packageDir -Filter '*.nupkg' -File)
    if ($packages.Count -ne 1) { throw 'Expected exactly one template package.' }
    # Separate template engine hive: do not replace or uninstall a maintainer's normal installed template.
    Invoke-Dotnet -Arguments @('new', 'install', $packages[0].FullName, '--debug:custom-hive', $hive)
    $matrix = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'template-option-matrix.json') -Raw | ConvertFrom-Json
    $passed = @()
    foreach ($combination in $matrix.combinations) {
        $auth = [string]$combination.authProvider
        $provider = [string]$combination.dbProvider
        $caseRoot = Join-Path $workspace "$auth-$provider/$name"
        Invoke-Dotnet -Arguments @('new', 'netcoreapp-template', '--name', $name, '--output', $caseRoot,
            '--skipRestore=true', "--authProvider=$auth", "--dbProvider=$provider", '--debug:custom-hive', $hive)
        Invoke-Validator -ScriptName 'Validate-ScaffoldManifest.ps1' -Arguments @('-ScaffoldRoot', $caseRoot)
        Invoke-Validator -ScriptName 'Assert-TemplateOptionScaffold.ps1' -Arguments @('-ScaffoldRoot', $caseRoot, '-AuthProvider', $auth, '-DbProvider', $provider)
        Invoke-Validator -ScriptName 'Test-PackageLockFiles.ps1' -Arguments @('-Root', $caseRoot)
        $probe = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'provider-validation/ProviderReleaseTests.cs') -Raw
        $probePath = Join-Path $caseRoot "tests/$name.Web.Tests/ProviderReleaseTests.cs"
        if (Test-Path -LiteralPath $probePath) { throw 'Maintainer-only probe was unexpectedly included in the scaffold.' }
        Set-Content -LiteralPath $probePath -Value $probe.Replace('ProjectTemplate', $name) -Encoding utf8
        Push-Location $caseRoot
        try { Invoke-Dotnet -Arguments @('restore', "$name.slnx", '--locked-mode') }
        finally { Pop-Location }
        $stage = switch ($provider) { 'sqlite' { 'Sqlite' } 'none' { 'None' } 'sqlserver' { 'SqlServerScaffold' } }
        if ($IncludeLiveSqlServer -and $provider -eq 'sqlserver' -and $auth -eq 'cookie') { $stage = 'SqlServerEmpty' }
        Invoke-ScaffoldTests -Root $caseRoot -Stage $stage
        Invoke-Validator -ScriptName 'Test-ApiVersioningBaseline.ps1' -Arguments @('-Root', $caseRoot)
        $passed += "$auth/$provider"
        if ($stage -eq 'SqlServerEmpty') {
            # Generate the provider's own migration with the selected EF tools version. This is design-time only;
            # the connection secret is never passed to the tool or placed in generated settings.
            $central = [xml](Get-Content -LiteralPath (Join-Path $repo 'Directory.Packages.props') -Raw)
            $efVersion = [string]$central.SelectSingleNode('//PackageVersion[@Include="Microsoft.EntityFrameworkCore.Design"]').Version
            Invoke-Dotnet -Arguments @('tool', 'install', 'dotnet-ef', '--version', $efVersion, '--tool-path', $toolDir, '--configfile', (Join-Path $repo 'nuget.config'))
            $ef = Join-Path $toolDir $(if ($IsWindows) { 'dotnet-ef.exe' } else { 'dotnet-ef' })
            Push-Location $caseRoot
            try {
                & $ef migrations add InitialSqlServer --project "src/$name.Infrastructure" --startup-project "src/$name.Web" --context ApplicationDbContext --output-dir Data/Migrations --configuration Release -- --environment Testing
                if ($LASTEXITCODE -ne 0) { throw 'SQL Server initial migration generation failed.' }
            } finally { Pop-Location }
            Invoke-ScaffoldTests -Root $caseRoot -Stage 'SqlServerInitial'
        }
    }
    if ((Get-FileHash -LiteralPath $fixture -Algorithm SHA256).Hash -ne $originalHash) { throw 'Published contract vector bytes changed.' }
    [ordered]@{
        status = $(if ($IncludeLiveSqlServer) { 'ValidationPassed' } else { 'ScaffoldValidationPassed_LiveSqlServerNotRun' })
        commit = (Get-Content -LiteralPath (Join-Path $runRoot 'commit.txt') -Raw).Trim()
        workspace = $workspace
        scaffolds = $passed
        liveSqlServer = [bool]$IncludeLiveSqlServer
        vectorSha256 = $originalHash
        inventoryRequiresMaintainerReview = $true
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath (Join-Path $runRoot 'summary.json')
    Write-Host "Provider validation evidence: $runRoot"
    if (-not $IncludeLiveSqlServer) { Write-Warning 'Live SQL Server validation was not run. Do not mark issue #742 complete.' }
} finally {
    Pop-Location
    foreach ($key in $environmentNames) { [Environment]::SetEnvironmentVariable($key, $savedEnvironment[$key], 'Process') }
}
