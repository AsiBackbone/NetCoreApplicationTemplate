#requires -Version 7.0
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$CandidatePackagePath,
    [string]$PublishedVersion,
    [string]$WorkRoot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$buildProperties = [xml](Get-Content -LiteralPath (Join-Path $repositoryRoot 'Directory.Build.props') -Raw)
$packageId = [string]$buildProperties.Project.PropertyGroup.TemplatePackageId
if ([string]::IsNullOrWhiteSpace($PublishedVersion)) {
    $PublishedVersion = [string]$buildProperties.Project.PropertyGroup.PublishedTemplatePackageVersion
}
$runId = [guid]::NewGuid().ToString('N')
if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path $repositoryRoot "artifacts/template-signature-policy/$runId"
} else {
    $WorkRoot = Join-Path ([System.IO.Path]::GetFullPath($WorkRoot)) $runId
}

function Invoke-Dotnet {
    param(
        [Parameter(Mandatory)][string[]]$Arguments,
        [switch]$ExpectFailure,
        [switch]$Quiet
    )

    $output = @(& dotnet @Arguments 2>&1)
    $exitCode = $LASTEXITCODE
    if (-not $Quiet) { $output | ForEach-Object { Write-Host $_ } }
    if ($ExpectFailure) {
        if ($exitCode -eq 0) { throw "Expected dotnet $($Arguments -join ' ') to fail." }
    } elseif ($exitCode -ne 0) {
        throw "dotnet $($Arguments -join ' ') failed with exit code $exitCode."
    }
    return $output -join [Environment]::NewLine
}

function Assert-SignaturePolicyFailure {
    param(
        [Parameter(Mandatory)][string]$Output,
        [Parameter(Mandatory)][string]$Case,
        [Parameter(Mandatory)][string]$ExpectedDiagnostic
    )

    # Match the specific diagnostic. A general word such as "signature" also matches
    # the evidence path or unrelated certificate warnings, so any failure would pass.
    if (-not $Output.Contains($ExpectedDiagnostic, [StringComparison]::OrdinalIgnoreCase)) {
        throw "$Case failed, but diagnostics did not contain the expected cause '$ExpectedDiagnostic'."
    }
}

function Write-NuGetConfig {
    param([string]$Directory, [string]$Source, [ValidateSet('accept', 'require')][string]$Mode)

    New-Item -ItemType Directory -Path $Directory -Force | Out-Null
    $trustedSigners = if ($Mode -eq 'require') {
@"
  <trustedSigners>
    <author name="intentionally-untrusted-test-signer">
      <certificate fingerprint="0000000000000000000000000000000000000000000000000000000000000000" hashAlgorithm="SHA256" allowUntrustedRoot="false" />
    </author>
  </trustedSigners>
"@
    } else { '' }
    $content = @"
<?xml version="1.0" encoding="utf-8"?>
<configuration>
  <config>
    <add key="signatureValidationMode" value="$Mode" />
  </config>
  <packageSources>
    <clear />
  </packageSources>
$trustedSigners</configuration>
"@
    Set-Content -LiteralPath (Join-Path $Directory 'nuget.config') -Value $content -Encoding utf8 -NoNewline
}

function Get-PackageVersion {
    param([Parameter(Mandatory)][string]$Path)

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $package = [System.IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $nuspecEntries = @($package.Entries | Where-Object { $_.FullName.EndsWith('.nuspec', [StringComparison]::OrdinalIgnoreCase) })
        if ($nuspecEntries.Count -ne 1) { throw "Expected one nuspec in '$Path'." }
        $reader = [System.IO.StreamReader]::new($nuspecEntries[0].Open())
        try { return [string]([xml]$reader.ReadToEnd()).package.metadata.version }
        finally { $reader.Dispose() }
    } finally { $package.Dispose() }
}

$candidate = (Resolve-Path -LiteralPath $CandidatePackagePath).Path
$candidateVersion = Get-PackageVersion -Path $candidate
$signedDirectory = Join-Path $WorkRoot 'signed'
$unsignedFeed = Join-Path $WorkRoot 'unsigned-feed'
$signedFeed = Join-Path $WorkRoot 'signed-feed'
$tamperedFeed = Join-Path $WorkRoot 'tampered-feed'
$contexts = Join-Path $WorkRoot 'contexts'
$cliHome = Join-Path $WorkRoot 'dotnet-home'
New-Item -ItemType Directory -Path $signedDirectory, $unsignedFeed, $signedFeed, $tamperedFeed, $contexts, $cliHome -Force | Out-Null
Copy-Item -LiteralPath $candidate -Destination $unsignedFeed

$lowerId = $packageId.ToLowerInvariant()
$lowerVersion = $PublishedVersion.ToLowerInvariant()
$signedPackage = Join-Path $signedDirectory "$packageId.$PublishedVersion.nupkg"
$downloadUri = "https://api.nuget.org/v3-flatcontainer/$lowerId/$lowerVersion/$lowerId.$lowerVersion.nupkg"
Invoke-WebRequest -Uri $downloadUri -OutFile $signedPackage
Copy-Item -LiteralPath $signedPackage -Destination $signedFeed

$tamperedPackage = Join-Path $tamperedFeed "$packageId.$PublishedVersion.nupkg"
Copy-Item -LiteralPath $signedPackage -Destination $tamperedPackage
Add-Type -AssemblyName System.IO.Compression
$archive = [System.IO.Compression.ZipFile]::Open($tamperedPackage, [System.IO.Compression.ZipArchiveMode]::Update)
try {
    $entry = $archive.CreateEntry('ncat-signature-policy-tamper.txt')
    $writer = [System.IO.StreamWriter]::new($entry.Open())
    try { $writer.Write('intentional signature-integrity negative case') }
    finally { $writer.Dispose() }
} finally {
    $archive.Dispose()
}

$environmentNames = @('DOTNET_CLI_HOME', 'DOTNET_MULTILEVEL_LOOKUP', 'NUGET_PACKAGES', 'NUGET_HTTP_CACHE_PATH', 'NUGET_PLUGINS_CACHE_PATH')
$savedEnvironment = @{}
foreach ($name in $environmentNames) { $savedEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }

$outcomes = [ordered]@{}
try {
    $env:DOTNET_CLI_HOME = $cliHome
    $env:DOTNET_MULTILEVEL_LOOKUP = '0'
    $env:NUGET_PACKAGES = Join-Path $WorkRoot 'nuget-packages'
    $env:NUGET_HTTP_CACHE_PATH = Join-Path $WorkRoot 'nuget-http-cache'
    $env:NUGET_PLUGINS_CACHE_PATH = Join-Path $WorkRoot 'nuget-plugins-cache'

    Invoke-Dotnet -Arguments @('nuget', 'verify', '--all', $signedPackage) | Out-Null
    $outcomes.signedPackageVerification = 'passed'
    $failure = Invoke-Dotnet -Arguments @('nuget', 'verify', '--all', $tamperedPackage) -ExpectFailure
    Assert-SignaturePolicyFailure -Output $failure -Case 'Tampered signed package verification' -ExpectedDiagnostic 'NU3008'
    $outcomes.tamperedSignedPackage = 'rejected'

    $acceptUnsigned = Join-Path $contexts 'accept-unsigned'
    Write-NuGetConfig -Directory $acceptUnsigned -Source $unsignedFeed -Mode accept
    Push-Location $acceptUnsigned
    try {
        Invoke-Dotnet -Arguments @('new', 'install', "$packageId::$candidateVersion", '--add-source', $unsignedFeed, '--debug:custom-hive', (Join-Path $acceptUnsigned 'hive'), '--prerelease') | Out-Null
    } finally { Pop-Location }
    $outcomes.unsignedAcceptMode = 'accepted'

    $requireUnsigned = Join-Path $contexts 'require-unsigned'
    Write-NuGetConfig -Directory $requireUnsigned -Source $unsignedFeed -Mode require
    Push-Location $requireUnsigned
    try {
        $failure = Invoke-Dotnet -Arguments @('new', 'install', "$packageId::$candidateVersion", '--add-source', $unsignedFeed, '--debug:custom-hive', (Join-Path $requireUnsigned 'hive'), '--prerelease', '--diagnostics') -ExpectFailure -Quiet
        Assert-SignaturePolicyFailure -Output $failure -Case 'Unsigned package under require mode' -ExpectedDiagnostic 'The package is unsigned'
    } finally { Pop-Location }
    $outcomes.unsignedRequireMode = 'rejected'

    $acceptSigned = Join-Path $contexts 'accept-signed'
    Write-NuGetConfig -Directory $acceptSigned -Source $signedFeed -Mode accept
    Push-Location $acceptSigned
    try {
        Invoke-Dotnet -Arguments @('new', 'install', "$packageId::$PublishedVersion", '--add-source', $signedFeed, '--debug:custom-hive', (Join-Path $acceptSigned 'hive')) | Out-Null
    } finally { Pop-Location }
    $outcomes.signedAcceptMode = 'accepted-and-verified'

    $requireUntrusted = Join-Path $contexts 'require-untrusted'
    Write-NuGetConfig -Directory $requireUntrusted -Source $signedFeed -Mode require
    Push-Location $requireUntrusted
    try {
        $failure = Invoke-Dotnet -Arguments @('new', 'install', "$packageId::$PublishedVersion", '--add-source', $signedFeed, '--debug:custom-hive', (Join-Path $requireUntrusted 'hive'), '--diagnostics') -ExpectFailure -Quiet
        Assert-SignaturePolicyFailure -Output $failure -Case 'Signed package outside trusted-signer policy' -ExpectedDiagnostic 'NU3034'
    } finally { Pop-Location }
    $outcomes.signedUntrustedRequireMode = 'rejected'

    $tampered = Join-Path $contexts 'accept-tampered'
    Write-NuGetConfig -Directory $tampered -Source $tamperedFeed -Mode accept
    Push-Location $tampered
    try {
        $failure = Invoke-Dotnet -Arguments @('new', 'install', "$packageId::$PublishedVersion", '--add-source', $tamperedFeed, '--debug:custom-hive', (Join-Path $tampered 'hive'), '--diagnostics') -ExpectFailure -Quiet
        Assert-SignaturePolicyFailure -Output $failure -Case 'Tampered signed package install' -ExpectedDiagnostic 'NU3008'
    } finally { Pop-Location }
    $outcomes.tamperedInstall = 'rejected'

    [ordered]@{
        schemaVersion = 1
        status = 'passed'
        sdkVersion = (& dotnet --version)
        candidatePackage = [System.IO.Path]::GetFileName($candidate)
        publishedSignedPackage = "$packageId::$PublishedVersion"
        signedPackageSha256 = (Get-FileHash -LiteralPath $signedPackage -Algorithm SHA256).Hash.ToLowerInvariant()
        signatureVerificationEnabled = $true
        signatureRequirementIsSeparatePolicy = $true
        outcomes = $outcomes
    } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $WorkRoot 'signature-policy-validation.json') -Encoding utf8

    Write-Host "Template package signature-policy validation passed. Evidence: $WorkRoot"
} finally {
    foreach ($name in $environmentNames) { [Environment]::SetEnvironmentVariable($name, $savedEnvironment[$name], 'Process') }
}
