[CmdletBinding()]
param(
    [ValidateNotNullOrEmpty()]
    [string]$Root = '.'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$resolvedRoot = (Resolve-Path -LiteralPath $Root).Path
$packagePattern = '^(Microsoft\.OpenApi|Microsoft\.AspNetCore\.OpenApi|Asp\.Versioning\.OpenApi|Swashbuckle|NSwag|Scalar\.AspNetCore)(\.|$)'
$registrationPattern = '\b(AddSwaggerGen|UseSwagger|UseSwaggerUI|AddOpenApiDocument|AddSwaggerDocument|UseOpenApi|UseSwaggerUi3?|MapScalarApiReference)\b'

$projects = @(
    foreach ($directory in @('src', 'tests')) {
        Get-ChildItem -LiteralPath (Join-Path $resolvedRoot $directory) -Filter '*.csproj' -File -Recurse |
            Where-Object {
                $relativePath = [System.IO.Path]::GetRelativePath($resolvedRoot, $_.FullName)
                $segments = $relativePath -split '[/\\]'
                'bin' -notin $segments -and 'obj' -notin $segments
            }
    }
)
if ($projects.Count -eq 0) {
    throw "No application or test projects found under '$resolvedRoot'."
}

$violations = [System.Collections.Generic.List[string]]::new()
$versioningFound = $false
$approvedOpenApi = @{
    'Microsoft.AspNetCore.OpenApi' = '^11\.'
    'Microsoft.OpenApi' = '^3\.'
    'Asp.Versioning.Mvc.ApiExplorer' = '^10\.'
}
$packagePattern = $packagePattern.Replace('Asp\.Versioning\.OpenApi', 'Asp\.Versioning\.(OpenApi|Mvc\.ApiExplorer)')
$found = @{}
foreach ($project in $projects) {
    $assetsPath = Join-Path $project.DirectoryName 'obj/project.assets.json'
    if (-not (Test-Path -LiteralPath $assetsPath -PathType Leaf)) {
        throw "Missing restored assets: $assetsPath. Run locked restore first."
    }

    $assets = Get-Content -LiteralPath $assetsPath -Raw | ConvertFrom-Json -AsHashtable
    if (-not $assets.Contains('libraries') -or $null -eq $assets['libraries']) {
        throw "Missing libraries in restored assets: $assetsPath"
    }

    $relativeProject = [System.IO.Path]::GetRelativePath($resolvedRoot, $project.FullName)
    foreach ($library in $assets['libraries'].GetEnumerator()) {
        if ($library.Value['type'] -ne 'package') {
            continue
        }
        $packageId = ($library.Key -split '/', 2)[0]
        if ($packageId -match $packagePattern) {
            $version = ($library.Key -split '/', 2)[1]
            if (-not $approvedOpenApi.ContainsKey($packageId) -or $version -notmatch $approvedOpenApi[$packageId]) {
                $violations.Add("$relativeProject resolves unreviewed OpenAPI dependency '$($library.Key)'.")
            }
            else {
                $found[$packageId] = $true
                Write-Host "$relativeProject resolves $($library.Key)"
            }
        }
        if ($packageId -match '^Asp\.Versioning\.') {
            Write-Host "$relativeProject resolves $($library.Key)"
            if ($packageId -eq 'Asp.Versioning.Mvc') {
                $versioningFound = $true
            }
        }
    }
}
if (-not $versioningFound) {
    $violations.Add('Asp.Versioning.Mvc is missing from the restored application/test dependency graph.')
}

foreach ($id in $approvedOpenApi.Keys) {
    if (-not $found.ContainsKey($id)) {
        $violations.Add("Required OpenAPI dependency '$id' was not restored.")
    }
}

# A central declaration is also a deliberate feature/dependency decision, even if not yet restored.
[xml]$central = Get-Content -LiteralPath (Join-Path $resolvedRoot 'Directory.Packages.props') -Raw
foreach ($entry in $central.SelectNodes('//PackageVersion')) {
    foreach ($id in @($entry.GetAttribute('Include'), $entry.GetAttribute('Update'))) {
        if ($id -match $packagePattern -and
            (-not $approvedOpenApi.ContainsKey($id) -or $entry.GetAttribute('Version') -notmatch $approvedOpenApi[$id])) {
            $violations.Add("Unreviewed central OpenAPI package declaration: $($entry.OuterXml)")
        }
    }
}

foreach ($file in Get-ChildItem -LiteralPath (Join-Path $resolvedRoot 'src') -Filter '*.cs' -File -Recurse) {
    $relativePath = [System.IO.Path]::GetRelativePath($resolvedRoot, $file.FullName)
    $segments = $relativePath -split '[/\\]'
    if ('bin' -in $segments -or 'obj' -in $segments) {
        continue
    }
    # Keep native registrations and transformers in the reviewed integration files.
    $nativePattern = '\b(AddOpenApi|MapOpenApi|AddDocumentTransformer|AddOperationTransformer|AddSchemaTransformer|IOpenApiDocumentTransformer|IOpenApiOperationTransformer|IOpenApiSchemaTransformer)\b'
    if ($file.Name -notin @('OpenApiServiceExtensions.cs', 'OpenApiEndpointExtensions.cs')) {
        foreach ($match in Select-String -LiteralPath $file.FullName -Pattern $nativePattern) {
            $violations.Add("$($relativePath):$($match.LineNumber) contains an unreviewed native OpenAPI registration/transformer marker.")
        }
    }
    # Conservative source tripwire, not a general-purpose C# parser or endpoint inventory.
    foreach ($match in Select-String -LiteralPath $file.FullName -Pattern $registrationPattern) {
        $violations.Add("$($relativePath):$($match.LineNumber) contains an unreviewed OpenAPI registration/transformer marker.")
    }
}

if ($violations.Count -gt 0) {
    throw "API versioning/OpenAPI baseline changed. Review the supported contract before changing this gate:`n$($violations -join [Environment]::NewLine)"
}
Write-Host "API versioning/OpenAPI baseline passed for $($projects.Count) restored projects under '$resolvedRoot'."
