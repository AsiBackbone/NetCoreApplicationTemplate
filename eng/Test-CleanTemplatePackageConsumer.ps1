#requires -Version 7.0
[CmdletBinding()]
param(
    [string]$PackagePath,
    [string]$PackageVersion,
    [string]$PackageSource,
    [string]$VerificationPackagePath,
    [string]$WorkRoot,
    [ValidateRange(1, 60)][int]$FeedInstallAttempts = 30,
    [ValidateRange(1, 120)][int]$FeedInstallDelaySeconds = 20
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$buildProperties = [xml](Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Raw)
$packageId = [string]$buildProperties.Project.PropertyGroup.TemplatePackageId
$templateShortName = [string]$buildProperties.Project.PropertyGroup.TemplateShortName
$configuration = [string]$buildProperties.Project.PropertyGroup.ReleaseConfiguration
$matrixPath = Join-Path $PSScriptRoot 'template-option-matrix.json'
$runId = [guid]::NewGuid().ToString('N')

if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $repositoryRoot "artifacts/clean-template-consumer/$runId"
} else {
    $WorkRoot = Join-Path ([System.IO.Path]::GetFullPath($WorkRoot)) $runId
}
$executionRoot = if ($IsWindows) {
    Join-Path ([System.IO.Path]::GetTempPath()) "n746-$($runId.Substring(0, 8))"
} else {
    Join-Path $WorkRoot 'workspace'
}

function Invoke-Dotnet {
    param([Parameter(Mandatory)][string[]]$Arguments)

    & dotnet @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "dotnet $($Arguments -join ' ') failed with exit code $LASTEXITCODE."
    }
}

function Invoke-Validator {
    param([Parameter(Mandatory)][string]$ScriptName, [string[]]$Arguments)

    & pwsh -NoProfile -NonInteractive -File (Join-Path $PSScriptRoot $ScriptName) @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$ScriptName failed with exit code $LASTEXITCODE." }
}

function Get-PackageIdentity {
    param([Parameter(Mandatory)][string]$Path)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::OpenRead((Resolve-Path -LiteralPath $Path).Path)
    try {
        $nuspecEntries = @($archive.Entries | Where-Object { $_.FullName.EndsWith('.nuspec', [StringComparison]::OrdinalIgnoreCase) })
        if ($nuspecEntries.Count -ne 1) {
            throw "Expected one nuspec in '$Path'; found $($nuspecEntries.Count)."
        }

        $reader = [System.IO.StreamReader]::new($nuspecEntries[0].Open())
        try { $nuspec = [xml]$reader.ReadToEnd() }
        finally { $reader.Dispose() }

        return [ordered]@{
            id = [string]$nuspec.package.metadata.id
            version = [string]$nuspec.package.metadata.version
        }
    } finally {
        $archive.Dispose()
    }
}

if ([string]::IsNullOrWhiteSpace($PackagePath) -eq [string]::IsNullOrWhiteSpace($PackageVersion)) {
    throw 'Specify exactly one of -PackagePath or -PackageVersion.'
}

$feed = Join-Path $executionRoot 'feed'
$consumerRoot = Join-Path $executionRoot 'consumers'
$cliHome = Join-Path $executionRoot 'dotnet-home'
$templateHive = Join-Path $executionRoot 'template-hive'
$nugetPackages = Join-Path $executionRoot 'nuget-packages'
$nugetHttpCache = Join-Path $executionRoot 'nuget-http-cache'
$installRoot = Join-Path $executionRoot 'install-context'
New-Item -ItemType Directory -Path $WorkRoot, $feed, $consumerRoot, $cliHome, $templateHive, $nugetPackages, $nugetHttpCache, $installRoot -Force | Out-Null

if (-not [string]::IsNullOrWhiteSpace($PackagePath)) {
    $resolvedPackage = (Resolve-Path -LiteralPath $PackagePath).Path
    $identity = Get-PackageIdentity -Path $resolvedPackage
    if ($identity.id -cne $packageId) {
        throw "Expected package id '$packageId', found '$($identity.id)'."
    }

    $PackageVersion = $identity.version
    Copy-Item -LiteralPath $resolvedPackage -Destination (Join-Path $feed ([System.IO.Path]::GetFileName($resolvedPackage)))
    $PackageSource = $feed
}

if ([string]::IsNullOrWhiteSpace($PackageSource)) {
    throw '-PackageSource is required when installing a published package version.'
}

if (-not [string]::IsNullOrWhiteSpace($VerificationPackagePath)) {
    $verificationIdentity = Get-PackageIdentity -Path $VerificationPackagePath
    if ($verificationIdentity.id -cne $packageId -or $verificationIdentity.version -cne $PackageVersion) {
        throw "Verification package identity '$($verificationIdentity.id)::$($verificationIdentity.version)' does not match '$packageId::$PackageVersion'."
    }
    Invoke-Dotnet -Arguments @('nuget', 'verify', '--all', (Resolve-Path -LiteralPath $VerificationPackagePath).Path)
}

$config = @"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <config>
    <add key="signatureValidationMode" value="accept" />
  </config>
  <packageSources>
    <clear />
  </packageSources>
</configuration>
"@
Set-Content -LiteralPath (Join-Path $installRoot 'nuget.config') -Value $config -Encoding utf8 -NoNewline

$environmentNames = @('DOTNET_CLI_HOME', 'DOTNET_MULTILEVEL_LOOKUP', 'NUGET_PACKAGES', 'NUGET_HTTP_CACHE_PATH', 'NUGET_PLUGINS_CACHE_PATH')
$savedEnvironment = @{}
foreach ($name in $environmentNames) {
    $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
}

$results = @()
try {
    $env:DOTNET_CLI_HOME = $cliHome
    $env:DOTNET_MULTILEVEL_LOOKUP = '0'
    $env:NUGET_PACKAGES = $nugetPackages
    $env:NUGET_HTTP_CACHE_PATH = $nugetHttpCache
    $env:NUGET_PLUGINS_CACHE_PATH = Join-Path $executionRoot 'nuget-plugins-cache'

    Push-Location $installRoot
    try {
        $installArguments = @(
            # .NET 11.0.100 documents '@', but its local-feed prerelease resolver currently
            # fails that form. Keep the accepted compatibility separator until the SDK fix lands.
            'new', 'install', "$packageId::$PackageVersion",
            '--add-source', $PackageSource,
            '--debug:custom-hive', $templateHive
        )
        if ($PackageVersion.Contains('-', [StringComparison]::Ordinal)) { $installArguments += '--prerelease' }

        # NuGet.org serves a new package for download before its index lists it, and the index is what
        # dotnet new install reads. Retry a feed install, without the cached index, until it appears.
        $maximumAttempts = if ($PackageSource.StartsWith('https://', [StringComparison]::OrdinalIgnoreCase)) { $FeedInstallAttempts } else { 1 }
        for ($attempt = 1; ; $attempt++) {
            try {
                Invoke-Dotnet -Arguments $installArguments
                break
            } catch {
                if ($attempt -ge $maximumAttempts) { throw }
                Write-Host "Package is not installable from the feed yet (attempt $attempt/$maximumAttempts)."
                Start-Sleep -Seconds $FeedInstallDelaySeconds
                Remove-Item -Path (Join-Path $nugetHttpCache '*') -Recurse -Force
            }
        }
        Invoke-Dotnet -Arguments @('new', 'list', $templateShortName, '--debug:custom-hive', $templateHive)
    } finally {
        Pop-Location
    }

    $matrix = Get-Content -LiteralPath $matrixPath -Raw | ConvertFrom-Json
    foreach ($combination in $matrix.combinations) {
        $auth = [string]$combination.authProvider
        $database = [string]$combination.dbProvider
        $name = 'ContosoSecurityPortal'
        $scaffoldRoot = Join-Path $consumerRoot "$auth-$database/$name"

        Invoke-Dotnet -Arguments @(
            'new', $templateShortName,
            '--name', $name,
            '--output', $scaffoldRoot,
            '--skipRestore=true',
            "--authProvider=$auth",
            "--dbProvider=$database",
            '--debug:custom-hive', $templateHive
        )

        Invoke-Validator -ScriptName 'Validate-ScaffoldManifest.ps1' -Arguments @('-ScaffoldRoot', $scaffoldRoot)
        Invoke-Validator -ScriptName 'Assert-TemplateOptionScaffold.ps1' -Arguments @('-ScaffoldRoot', $scaffoldRoot, '-AuthProvider', $auth, '-DbProvider', $database)
        Invoke-Validator -ScriptName 'Test-PackageLockFiles.ps1' -Arguments @('-Root', $scaffoldRoot)

        Push-Location $scaffoldRoot
        try {
            $solution = "$name.slnx"
            Invoke-Dotnet -Arguments @('restore', $solution, '--locked-mode')
            Invoke-Dotnet -Arguments @('build', $solution, '--configuration', $configuration, '--no-restore')
            Invoke-Dotnet -Arguments @('test', '--solution', $solution, '--configuration', $configuration, '--no-build', '--no-restore')
        } finally {
            Pop-Location
        }

        $results += [ordered]@{ authProvider = $auth; dbProvider = $database; status = 'passed' }
    }

    $summary = [ordered]@{
        schemaVersion = 1
        status = 'passed'
        packageId = $packageId
        packageVersion = $PackageVersion
        packageSource = $PackageSource
        installedPackageSha256 = $(if ($PackagePath) { (Get-FileHash -LiteralPath $resolvedPackage -Algorithm SHA256).Hash.ToLowerInvariant() } else { $null })
        verificationPackageSha256 = $(if ($VerificationPackagePath) { (Get-FileHash -LiteralPath $VerificationPackagePath -Algorithm SHA256).Hash.ToLowerInvariant() } else { $null })
        sdkVersion = (& dotnet --version)
        configuration = $configuration
        testCommand = "dotnet test --solution <name>.slnx --configuration $configuration --no-build --no-restore"
        cleanTemplateHive = $templateHive
        executionRoot = $executionRoot
        combinations = $results
    }
    $summary | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $WorkRoot 'consumer-validation.json') -Encoding utf8
    Write-Host "Clean template package consumer validation passed. Evidence: $WorkRoot"
} finally {
    foreach ($name in $environmentNames) {
        [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process')
    }
}
