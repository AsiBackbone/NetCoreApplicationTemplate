#requires -Version 7.4
<#
.SYNOPSIS
Tests the public feature tutorial in a disposable application.

.DESCRIPTION
Checks that examples/public-notices is neither in the template package nor in a default scaffold, and that the code in
docs/articles/public-feature-tutorial.md matches it. It then generates a cookie/SQLite application, adds the example as
the tutorial describes, and runs all of the application's tests, including the example's access tests.

Two negative cases follow. The access tests must fail when the application stops requiring sign-in by default, and when
the public action requires authorization.

Everything happens in a temporary directory, which is deleted afterwards. Installed templates are not changed.

.PARAMETER PackagePath
The template package to test. The template is packed from this checkout when it is omitted.

.EXAMPLE
./eng/Test-PublicFeatureExample.ps1
#>
[CmdletBinding()]
param(
    [string]$PackagePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$name = 'ContosoPortal'
$accessTests = 'PublicNoticesTests'
$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$example = Join-Path $repositoryRoot 'examples/public-notices'
$tutorial = Join-Path $repositoryRoot 'docs/articles/public-feature-tutorial.md'

function Invoke-DotNet {
    # Returns the output. Output of a failed command becomes part of the error.
    param([Parameter(Mandatory = $true)][string[]]$Arguments)

    $output = @(& dotnet @Arguments 2>&1 | ForEach-Object { "$_" })
    if ($LASTEXITCODE -ne 0) {
        throw "dotnet $($Arguments -join ' ') failed with exit code $LASTEXITCODE.$([Environment]::NewLine)$($output -join [Environment]::NewLine)"
    }

    $output
}

function Get-NormalizedText {
    param([Parameter(Mandatory = $true)][string]$Path)

    [System.IO.File]::ReadAllText($Path).Replace("`r`n", "`n").Trim()
}

function Assert-AccessTestsFail {
    # The named tests, and only those, must fail. A build error or a missing test must not pass as a detected mistake.
    param([string]$Case, [string[]]$Expected)

    $output = @(& dotnet test --project "tests/$name.Web.Tests" --configuration Release --no-build --no-restore -- --filter-class "*.$accessTests" 2>&1 |
            ForEach-Object { "$_" -replace '\e\[[0-9;]*m', '' })
    $exitCode = $LASTEXITCODE
    $failed = @($output | Select-String -Pattern "^\s*failed \S+\.$accessTests\.(\w+)" | ForEach-Object { $_.Matches[0].Groups[1].Value } | Sort-Object -Unique)
    if ($exitCode -eq 0 -or (Compare-Object @($Expected | Sort-Object) $failed)) {
        throw "$Case should fail $($Expected -join ', '). Failed tests: $($failed -join ', ').$([Environment]::NewLine)$($output -join [Environment]::NewLine)"
    }

    # The failure was expected. GitHub Actions would otherwise use this exit code as the result of the step.
    $global:LASTEXITCODE = 0
    Write-Host "Passed: $Case is detected by $($failed -join ', ')"
}

$exampleFiles = @(Get-ChildItem -LiteralPath $example -File -Recurse |
        ForEach-Object { [System.IO.Path]::GetRelativePath($example, $_.FullName).Replace('\', '/') } |
        Where-Object { $_ -notmatch '(^|/)(bin|obj)/' })
if ($exampleFiles.Count -eq 0) { throw "No example files were found in '$example'." }

# The tutorial shows the code inline so that it can be read on GitHub.
$tutorialText = Get-NormalizedText $tutorial
foreach ($file in $exampleFiles | Where-Object { $_ -notlike '*packages.lock.json' }) {
    if (-not $tutorialText.Contains("`n$(Get-NormalizedText (Join-Path $example $file))`n")) {
        throw "The code for '$file' in docs/articles/public-feature-tutorial.md does not match examples/public-notices."
    }
}
Write-Host 'Passed: the tutorial matches the example files'

$workspace = Join-Path ([System.IO.Path]::GetTempPath()) "ncp-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Path $workspace | Out-Null
$savedFallback = $env:ContosoPortal__Authorization__RequireAuthenticatedUserByDefault
$gitEnvironment = @(Get-ChildItem Env: | Where-Object { $_.Name -like 'GIT_*' })
$savedLanguage = $env:DOTNET_CLI_UI_LANGUAGE
$location = Get-Location
try {
    # The test summary and negative-case diagnostics below use English labels.
    $env:DOTNET_CLI_UI_LANGUAGE = 'en'
    # A hook or wrapper may point Git at the caller's repository even with -C.
    foreach ($variable in $gitEnvironment) {
        [Environment]::SetEnvironmentVariable($variable.Name, [NullString]::Value, 'Process')
    }
    if ([string]::IsNullOrWhiteSpace($PackagePath)) {
        $packages = Join-Path $workspace 'package'
        Invoke-DotNet @('pack', (Join-Path $PSScriptRoot 'NetCoreApplicationTemplate.Template.csproj'), '--configuration', 'Release', '--output', $packages) | Out-Null
        $PackagePath = (Get-ChildItem -LiteralPath $packages -Filter '*.nupkg' -File).FullName
    }
    $PackagePath = (Resolve-Path -LiteralPath $PackagePath).Path

    # Paths in the package use the template's own name instead of the application's.
    $archive = [System.IO.Compression.ZipFile]::OpenRead($PackagePath)
    try { $entries = @($archive.Entries.FullName) }
    finally { $archive.Dispose() }
    $templatePaths = $exampleFiles | ForEach-Object { "content/$($_.Replace($name, 'ProjectTemplate'))" }
    $shipped = @($entries | Where-Object { $_ -like 'content/examples/*' -or $_ -in $templatePaths })
    if ($shipped.Count -gt 0) { throw "The template package contains the example: $($shipped -join ', ')" }

    $hive = Join-Path $workspace 'hive'
    $application = Join-Path $workspace 'app'
    Invoke-DotNet @('new', 'install', $PackagePath, '--debug:custom-hive', $hive) | Out-Null
    Invoke-DotNet @(
        'new', 'netcoreapp-template', '--name', $name, '--output', $application, '--authProvider', 'cookie', '--dbProvider', 'sqlite',
        '--skipRestore', 'true', '--no-update-check', '--debug:custom-hive', $hive) | Out-Null

    $shipped = @($exampleFiles | Where-Object { Test-Path -LiteralPath (Join-Path $application $_) })
    $mentions = @(Get-ChildItem -LiteralPath $application -File -Recurse | Select-String -Pattern 'PublicNotice' -List | ForEach-Object Path)
    if ($shipped.Count -gt 0 -or $mentions.Count -gt 0 -or (Test-Path -LiteralPath (Join-Path $application 'examples'))) {
        throw "The default scaffold contains the example: $(($shipped + $mentions) -join ', ')"
    }
    Write-Host 'Passed: the example is not in the package or the default scaffold'

    # Source Link warns about a missing repository or remote, and CI builds treat warnings as errors. Nothing contacts it.
    & git init --quiet $application
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the example repository.' }
    & git -C $application remote add origin https://github.com/contoso/portal.git
    if ($LASTEXITCODE -ne 0) { throw 'Could not configure the example remote.' }
    & git -C $application -c user.name=Test -c user.email=test@example.invalid commit --quiet --allow-empty --message 'Start'
    if ($LASTEXITCODE -ne 0) { throw 'The Git repository for the application could not be created.' }

    # The same commands as in the tutorial
    Set-Location -LiteralPath $application
    foreach ($file in $exampleFiles) {
        New-Item -ItemType Directory -Path (Split-Path -Parent $file) -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $example $file) -Destination $file
    }
    Invoke-DotNet @('sln', "$name.slnx", 'add', "src/$name.Notices") | Out-Null
    Invoke-DotNet @('add', "src/$name.Web", 'reference', "src/$name.Notices") | Out-Null
    Invoke-DotNet @('restore', "$name.slnx", '--force-evaluate') | Out-Null
    Invoke-DotNet @('restore', "$name.slnx", '--locked-mode') | Out-Null
    # Build servers would outlive the test and hold files in the workspace open.
    $build = @('build', "$name.slnx", '--configuration', 'Release', '--no-restore', '--disable-build-servers')
    Invoke-DotNet $build | Out-Null

    $sampleLock = Get-NormalizedText (Join-Path $example "src/$name.Notices/packages.lock.json")
    if ((Get-NormalizedText (Join-Path $application "src/$name.Notices/packages.lock.json")) -cne $sampleLock) {
        throw 'The lock file in examples/public-notices is out of date.'
    }

    $results = Invoke-DotNet @('test', '--project', "tests/$name.Web.Tests", '--configuration', 'Release', '--no-build', '--no-restore', '--', '--filter-class', "*.$accessTests")
    $summary = ($results -join "`n") -replace '\e\[[0-9;]*m', ''
    if ($summary -notmatch '(?m)^\s*succeeded: 4\s*$') {
        throw "Expected all four access tests to pass.`n$summary"
    }
    Write-Host 'Passed: all four access tests'
    Invoke-DotNet @('test', '--solution', "$name.slnx", '--configuration', 'Release', '--no-build', '--no-restore') | Out-Null
    Write-Host 'Passed: all tests of the application with the example'

    $env:ContosoPortal__Authorization__RequireAuthenticatedUserByDefault = 'false'
    Assert-AccessTestsFail 'Turning off the fallback policy' @('Notices_ArePublic_OnlyForGet', 'ProtectedPage_RedirectsAnonymousVisitorToLogin')
    $env:ContosoPortal__Authorization__RequireAuthenticatedUserByDefault = $savedFallback

    $controller = Join-Path $application "src/$name.Web/Controllers/NoticesController.cs"
    $source = [System.IO.File]::ReadAllText($controller)
    $changed = $source.Replace('[AllowAnonymous]', '[Authorize]')
    if ($changed -ceq $source) { throw 'NoticesController.cs has no [AllowAnonymous] attribute to replace.' }
    [System.IO.File]::WriteAllText($controller, $changed)
    Invoke-DotNet $build | Out-Null
    Assert-AccessTestsFail 'Replacing [AllowAnonymous] with [Authorize]' @('Notices_AreShown_ToAnonymousVisitor')
}
finally {
    Set-Location -LiteralPath $location
    $env:DOTNET_CLI_UI_LANGUAGE = $savedLanguage
    $env:ContosoPortal__Authorization__RequireAuthenticatedUserByDefault = $savedFallback
    foreach ($variable in $gitEnvironment) {
        [Environment]::SetEnvironmentVariable($variable.Name, $variable.Value, 'Process')
    }
    Remove-Item -LiteralPath $workspace -Recurse -Force -ErrorAction Continue
}

Write-Host 'Public feature example test passed.'
