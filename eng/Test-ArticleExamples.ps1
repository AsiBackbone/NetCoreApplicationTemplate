#requires -Version 7.4
<#
.SYNOPSIS
Builds and runs the C# examples from the audit articles in a disposable application.

.DESCRIPTION
Checks that every C# block in the covered articles appears unchanged in examples/audit-articles. It then generates a
cookie/SQLite application, adds those files to its test project, and runs their tests.

To cover another article, add it to $articles and mark its code in the example files in article order.

Everything happens in a temporary directory, which is deleted afterwards. Installed templates are not changed.

.PARAMETER PackagePath
The template package to test. The template is packed from this checkout when it is omitted.

.EXAMPLE
./eng/Test-ArticleExamples.ps1
#>
[CmdletBinding()]
param(
    [string]$PackagePath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $false

$name = 'ContosoPortal'
$testClass = 'AuditArticleExamplesTests'
$testCount = 5
$articles = @(
    'audit-accountability-integration.md'
    'audit-completion-outbox.md'
    'audit-reconciliation.md'
    'dbcontext-audit-state-isolation.md'
)
$repositoryRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$example = Join-Path $repositoryRoot 'examples/audit-articles'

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

$exampleFiles = @(Get-ChildItem -LiteralPath $example -Filter '*.cs' -File -Recurse)
if ($exampleFiles.Count -eq 0) { throw "No example files were found in '$example'." }
$sources = @{}
foreach ($file in $exampleFiles) {
    $source = Get-NormalizedText $file.FullName
    $pattern = '(?ms)^( *)// Begin example (\S+)\n(.*?)\n\1// End example$'
    foreach ($region in [regex]::Matches($source, $pattern)) {
        $indent = $region.Groups[1].Value
        $sources.Add($region.Groups[2].Value, ($region.Groups[3].Value -replace "(?m)^$indent", ''))
    }
}

# An article shows each example without the indentation it has inside a method or class.
foreach ($article in $articles) {
    $text = Get-NormalizedText (Join-Path $repositoryRoot "docs/articles/$article")
    $blocks = @([regex]::Matches($text, '(?ims)^[ \t]*(`{3,}|~{3,})[ \t]*(?:csharp|cs|c#)(?=[ \t\n])[^\n]*\n(.*?)\n[ \t]*\1[ \t]*$'))
    if ($blocks.Count -eq 0) { throw "No C# examples were found in docs/articles/$article." }

    $index = 0
    foreach ($block in $blocks) {
        $index++
        $key = "${article}:$index"
        $code = $block.Groups[2].Value
        if ($sources[$key] -cne $code) {
            $line = $text.Substring(0, $block.Index).Split("`n").Count
            throw "The C# example at docs/articles/${article}:$line does not match region $key in examples/audit-articles. Make the same change in both places.`n$code"
        }
        $sources.Remove($key)
    }

    Write-Host "Passed: all $($blocks.Count) examples in $article match the example files"
}

if ($sources.Count) { throw "Missing article examples: $($sources.Keys -join ', ')" }

$workspace = Join-Path ([System.IO.Path]::GetTempPath()) "nca-$([guid]::NewGuid().ToString('N').Substring(0, 8))"
New-Item -ItemType Directory -Path $workspace | Out-Null
$gitEnvironment = @(Get-ChildItem Env: | Where-Object { $_.Name -like 'GIT_*' })
$savedLanguage = $env:DOTNET_CLI_UI_LANGUAGE
$location = Get-Location
try {
    # The test summary below uses English labels.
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

    $hive = Join-Path $workspace 'hive'
    $application = Join-Path $workspace 'app'
    Invoke-DotNet @('new', 'install', $PackagePath, '--debug:custom-hive', $hive) | Out-Null
    Invoke-DotNet @(
        'new', 'netcoreapp-template', '--name', $name, '--output', $application, '--authProvider', 'cookie', '--dbProvider', 'sqlite',
        '--skipRestore', 'true', '--no-update-check', '--debug:custom-hive', $hive) | Out-Null

    # Source Link warns about a missing repository or remote, and CI builds treat warnings as errors. Nothing contacts it.
    & git init --quiet $application
    if ($LASTEXITCODE -ne 0) { throw 'Could not initialize the example repository.' }
    & git -C $application remote add origin https://github.com/contoso/portal.git
    if ($LASTEXITCODE -ne 0) { throw 'Could not configure the example remote.' }
    & git -C $application -c user.name=Test -c user.email=test@example.invalid commit --quiet --allow-empty --message 'Start'
    if ($LASTEXITCODE -ne 0) { throw 'The Git repository for the application could not be created.' }

    Set-Location -LiteralPath $application
    foreach ($file in $exampleFiles) {
        $destination = [System.IO.Path]::GetRelativePath($example, $file.FullName)
        if (Test-Path -LiteralPath $destination) { throw "The generated application already contains '$destination'." }
        Copy-Item -LiteralPath $file.FullName -Destination $destination
    }

    $project = "tests/$name.Web.Tests"
    Invoke-DotNet @('restore', $project, '--locked-mode') | Out-Null
    # Build servers would outlive the test and hold files in the workspace open.
    Invoke-DotNet @('build', $project, '--configuration', 'Release', '--no-restore', '--disable-build-servers') | Out-Null
    Write-Host 'Passed: the examples compile in a generated application'

    $results = Invoke-DotNet @('test', '--project', $project, '--configuration', 'Release', '--no-build', '--no-restore', '--', '--filter-class', "*.$testClass")
    $summary = ($results -join "`n") -replace '\e\[[0-9;]*m', ''
    if ($summary -notmatch "(?m)^\s*succeeded: $testCount\s*$") {
        throw "Expected all $testCount example tests to pass.`n$summary"
    }
    Write-Host "Passed: all $testCount example tests"
}
finally {
    Set-Location -LiteralPath $location
    $env:DOTNET_CLI_UI_LANGUAGE = $savedLanguage
    foreach ($variable in $gitEnvironment) {
        [Environment]::SetEnvironmentVariable($variable.Name, $variable.Value, 'Process')
    }
    Remove-Item -LiteralPath $workspace -Recurse -Force -ErrorAction Continue
}

Write-Host 'Article example test passed.'
