[CmdletBinding()]
param(
    [string]$ExpectedVersion,
    [string]$TagName,
    [string]$PackageDirectory
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$failures = [System.Collections.Generic.List[string]]::new()
$repoRoot = Split-Path -Parent $PSScriptRoot

function Add-Failure {
    param([string]$Message)

    $script:failures.Add($Message)
}

function Resolve-RepositoryPath {
    param([string]$RelativePath)

    return Join-Path $repoRoot $RelativePath
}

function Get-RequiredFileText {
    param([string]$RelativePath)

    $path = Resolve-RepositoryPath $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Add-Failure "Required file was not found: $RelativePath"
        return ''
    }

    return Get-Content -LiteralPath $path -Raw
}

function Get-ProjectProperty {
    param(
        [string]$RelativePath,
        [string]$PropertyName,
        [bool]$Required = $true
    )

    $path = Resolve-RepositoryPath $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Add-Failure "Required project file was not found: $RelativePath"
        return $null
    }

    [xml]$project = Get-Content -LiteralPath $path -Raw
    $nodes = @($project.Project.PropertyGroup.ChildNodes | Where-Object {
        $_.NodeType -eq [System.Xml.XmlNodeType]::Element -and $_.Name -eq $PropertyName
    })

    if ($nodes.Count -eq 0) {
        if ($Required) {
            Add-Failure "Property '$PropertyName' was not found in $RelativePath."
        }

        return $null
    }

    return $nodes[0].InnerText.Trim()
}

function Resolve-Version {
    param(
        [string]$VersionPrefix,
        [string]$VersionSuffix
    )

    if ([string]::IsNullOrWhiteSpace($VersionSuffix)) {
        return $VersionPrefix
    }

    return "$VersionPrefix-$VersionSuffix"
}

function Assert-Equal {
    param(
        [string]$Actual,
        [string]$Expected,
        [string]$Description
    )

    if ($Actual -ne $Expected) {
        Add-Failure "$Description expected '$Expected' but found '$Actual'."
    }
}

function Assert-Matches {
    param(
        [string]$Text,
        [string]$Pattern,
        [string]$Description
    )

    if ($Text -notmatch $Pattern) {
        Add-Failure "$Description was not found or did not match expected version '$ExpectedVersion'."
    }
}

function Get-RegexGroupValue {
    param(
        [string]$Text,
        [string]$Pattern,
        [string]$GroupName,
        [string]$Description,
        [bool]$Required = $true
    )

    $match = [regex]::Match($Text, $Pattern)
    if (-not $match.Success) {
        if ($Required) {
            Add-Failure "$Description was not found."
        }

        return $null
    }

    return $match.Groups[$GroupName].Value
}

$directoryVersionPrefix = Get-ProjectProperty 'Directory.Build.props' 'VersionPrefix'
$directoryVersionSuffix = Get-ProjectProperty 'Directory.Build.props' 'VersionSuffix' $false
$publishedTemplatePackageVersion = Get-ProjectProperty 'Directory.Build.props' 'PublishedTemplatePackageVersion'
$directoryVersionSuffix = if ($null -eq $directoryVersionSuffix) { '' } else { $directoryVersionSuffix }
$resolvedDirectoryVersion = Resolve-Version $directoryVersionPrefix $directoryVersionSuffix

if ([string]::IsNullOrWhiteSpace($ExpectedVersion)) {
    $ExpectedVersion = $resolvedDirectoryVersion
}

if ($ExpectedVersion -notmatch '^\d+\.\d+\.\d+(-[0-9A-Za-z][0-9A-Za-z.-]*)?$') {
    Add-Failure "Expected version '$ExpectedVersion' is not a supported semantic version. Use MAJOR.MINOR.PATCH with an optional prerelease suffix."
}

Assert-Equal $resolvedDirectoryVersion $ExpectedVersion 'Directory.Build.props resolved version'
Assert-Equal (Get-ProjectProperty 'Directory.Build.props' 'AssemblyVersion') "$directoryVersionPrefix.0" 'Directory.Build.props AssemblyVersion'
Assert-Equal (Get-ProjectProperty 'Directory.Build.props' 'FileVersion') "$directoryVersionPrefix.0" 'Directory.Build.props FileVersion'

$templateProjectPath = 'eng/NetCoreApplicationTemplate.Template.csproj'
foreach ($centralProperty in @('TargetFramework', 'VersionPrefix', 'VersionSuffix', 'Version', 'PackageVersion', 'AssemblyVersion', 'FileVersion')) {
    $localValue = Get-ProjectProperty $templateProjectPath $centralProperty $false
    if ($null -ne $localValue) {
        Add-Failure "$templateProjectPath must inherit '$centralProperty' from Directory.Build.props instead of declaring '$localValue'."
    }
}

$versionPattern = '\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?'
$escapedVersion = [regex]::Escape($ExpectedVersion)
$escapedPackageId = [regex]::Escape('NetCoreApplicationTemplate')

$readme = Get-RequiredFileText 'README.md'

# The README Current Release block represents the latest published GitHub
# release. During release preparation the package version may be newer.
# publish-release.yml advances this block after the GitHub release is published.
$publishedReleaseMatch = [regex]::Match(
    $readme,
    'Current release:\s*__\[Release (?<labelVersion>\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?)\]\([^\)]*/releases/tag/v(?<urlVersion>\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?)\)__'
)
$publishedReleaseVersion = $null

if (-not $publishedReleaseMatch.Success) {
    Add-Failure 'README current-release block was not found or was malformed.'
}
else {
    $publishedLabelVersion = $publishedReleaseMatch.Groups['labelVersion'].Value
    $publishedUrlVersion = $publishedReleaseMatch.Groups['urlVersion'].Value
    Assert-Equal $publishedUrlVersion $publishedLabelVersion 'README current-release URL version'
    $publishedReleaseVersion = $publishedLabelVersion

    $publishedTagMatch = [regex]::Match(
        $readme,
        '(?m)^Tag:\s*\x60v(?<tagVersion>\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?)\x60\s*$'
    )

    if (-not $publishedTagMatch.Success) {
        Add-Failure 'README current-release tag was not found or was malformed.'
    }
    else {
        Assert-Equal $publishedTagMatch.Groups['tagVersion'].Value $publishedLabelVersion 'README current-release tag version'
    }
}

# The latest published release can trail the repository version while the next
# release is prepared, but it can never be newer than the repository version.
if ($null -ne $publishedReleaseVersion) {
    Assert-Equal $publishedTemplatePackageVersion $publishedReleaseVersion 'Directory.Build.props published template package version'

    $publishedSemanticVersion = $null
    $expectedSemanticVersion = $null

    if ([System.Management.Automation.SemanticVersion]::TryParse($publishedReleaseVersion, [ref]$publishedSemanticVersion) -and
        [System.Management.Automation.SemanticVersion]::TryParse($ExpectedVersion, [ref]$expectedSemanticVersion) -and
        $publishedSemanticVersion -gt $expectedSemanticVersion) {
        Add-Failure "README current release '$publishedReleaseVersion' is newer than repository version '$ExpectedVersion'."
    }
}

# The support policy repeats the latest published release in two current-facing
# markers. Both must follow the README Current Release block, which
# publish-release.yml advances together with them after each stable release.
$support = Get-RequiredFileText 'SUPPORT.md'
$supportMarkers = @(
    [pscustomobject]@{
        Description = 'SUPPORT.md maintenance-posture latest published release'
        Pattern = "Release\s+\x60(?<version>$versionPattern)\x60\s+is\s+the\s+latest\s+published\s+release\."
    },
    [pscustomobject]@{
        Description = 'SUPPORT.md version support lifecycle latest release'
        Pattern = "(?m)^\|\s*\x60(?<line>\d+)\.x\x60\s*\|\s*Current stable line;\s*latest\s+release\s+\x60(?<version>$versionPattern)\x60"
    }
)

foreach ($supportMarker in $supportMarkers) {
    $markerMatches = @([regex]::Matches($support, $supportMarker.Pattern))

    if ($markerMatches.Count -ne 1) {
        Add-Failure "$($supportMarker.Description) marker must appear exactly once in SUPPORT.md; found $($markerMatches.Count)."
        continue
    }

    if ($null -eq $publishedReleaseVersion) {
        continue
    }

    $markerVersion = $markerMatches[0].Groups['version'].Value
    if ($markerVersion -ne $publishedReleaseVersion) {
        Add-Failure "$($supportMarker.Description) expected '$publishedReleaseVersion' from the README Current Release block but found '$markerVersion'."
    }

    $markerLine = $markerMatches[0].Groups['line']
    if ($markerLine.Success) {
        $publishedMajor = $publishedReleaseVersion.Split('.')[0]
        if ($markerLine.Value -ne $publishedMajor) {
            Add-Failure "$($supportMarker.Description) names the '$($markerLine.Value).x' line, but the README current release '$publishedReleaseVersion' belongs to the '$publishedMajor.x' line."
        }
    }
}

# The documentation homepage and consumer installation instructions describe the
# latest *published* stable release. A prepared repository/package version can
# be newer; do not rewrite these pages to an unpublished candidate.
if ($null -ne $publishedReleaseVersion) {
    $homepageContent = Get-RequiredFileText 'docs/index.md'
    $packaging = Get-RequiredFileText 'docs/articles/template-packaging.md'
    $releaseNotesFile = "release-notes-$($publishedReleaseVersion.Replace('.', '')).md"
    $releaseNotesPath = "docs/articles/$releaseNotesFile"
    $releaseUrl = "https://github.com/AsiBackbone/NetCoreApplicationTemplate/releases/tag/v$publishedReleaseVersion"
    $expectedHomeRow = "| Current release | [$publishedReleaseVersion]($releaseUrl) ([release notes](articles/$releaseNotesFile)) |"

    if (-not $homepageContent.Contains($expectedHomeRow, [System.StringComparison]::Ordinal)) {
        Add-Failure "docs/index.md current release row must identify published version '$publishedReleaseVersion' and link its release notes."
    }
    if (-not (Test-Path -LiteralPath (Resolve-RepositoryPath $releaseNotesPath) -PathType Leaf)) {
        Add-Failure "Published release notes not found at '$releaseNotesPath'."
    }

    $expectedPackagingVersion = '| Current package version | ' + [char]96 + $publishedReleaseVersion + [char]96 + ' |'
    if (-not $packaging.Contains($expectedPackagingVersion, [System.StringComparison]::Ordinal)) {
        Add-Failure "docs/articles/template-packaging.md current package version must equal published version '$publishedReleaseVersion'."
    }
    $expectedInstallCommand = "dotnet new install NetCoreApplicationTemplate::$publishedReleaseVersion"
    if (-not $packaging.Contains($expectedInstallCommand, [System.StringComparison]::Ordinal)) {
        Add-Failure "docs/articles/template-packaging.md published install command must use '$publishedReleaseVersion'."
    }
    $expectedLocalPackage = "NetCoreApplicationTemplate.$publishedReleaseVersion.nupkg"
    if (-not $packaging.Contains($expectedLocalPackage, [System.StringComparison]::Ordinal)) {
        Add-Failure "docs/articles/template-packaging.md pinned package example must use '$publishedReleaseVersion'."
    }
}

Assert-Matches $readme "$escapedPackageId\.$escapedVersion\.nupkg" 'README package install example'
$citationExpectedVersion = if ($ExpectedVersion.Contains('-') -and $null -ne $publishedReleaseVersion) {
    $publishedReleaseVersion
}
else {
    $ExpectedVersion
}
Assert-Matches $readme "Version $([regex]::Escape($citationExpectedVersion))\. Zenodo\. MIT License\." 'README citation version'

$packageReadme = Get-RequiredFileText 'PACKAGE-README.md'
Assert-Matches $packageReadme "$escapedPackageId\.$escapedVersion\.nupkg" 'PACKAGE-README package install example'

$citation = Get-RequiredFileText 'CITATION.cff'
$citationVersion = Get-RegexGroupValue $citation '(?m)^version:\s*["'']?(?<version>[^"''\r\n]+)["'']?\s*$' 'version' 'CITATION.cff version metadata'
if ($null -ne $citationVersion) {
    Assert-Equal $citationVersion $citationExpectedVersion 'CITATION.cff version metadata'
}

$zenodoText = Get-RequiredFileText '.zenodo.json'
if (-not [string]::IsNullOrWhiteSpace($zenodoText)) {
    try {
        $zenodo = $zenodoText | ConvertFrom-Json
        Assert-Equal ([string]$zenodo.version) $citationExpectedVersion '.zenodo.json version metadata'
    }
    catch {
        Add-Failure ".zenodo.json is not valid JSON: $($_.Exception.Message)"
    }
}

if (-not $ExpectedVersion.Contains('-')) {
    $releaseNotesFile = "docs/articles/release-notes-$($ExpectedVersion.Replace('.', '')).md"
    $releaseNotes = Get-RequiredFileText $releaseNotesFile
    Assert-Matches $releaseNotes "(?m)^#\s+NetCoreApplicationTemplate\s+$escapedVersion\s+Release\s+Notes\s*$" 'Stable release notes heading'

    if (-not [string]::IsNullOrWhiteSpace($TagName) -and
        $releaseNotes.Contains('**Candidate status:**', [System.StringComparison]::Ordinal)) {
        Add-Failure "$releaseNotesFile still contains the candidate-status notice. Remove it before creating '$TagName'."
    }
}

$changelog = Get-RequiredFileText 'CHANGELOG.md'
$changelogMatch = [regex]::Match(
    $changelog,
    '(?m)^##\s+(?<version>\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?)\s+-\s+(?<date>\d{4}-\d{2}-\d{2}|Unreleased)\s*$')
if ($changelogMatch.Success) {
    Assert-Equal $changelogMatch.Groups['version'].Value $ExpectedVersion 'CHANGELOG latest version heading'

    if (-not [string]::IsNullOrWhiteSpace($TagName) -and
        $changelogMatch.Groups['date'].Value -eq 'Unreleased') {
        Add-Failure "CHANGELOG.md still marks $ExpectedVersion as Unreleased. Replace it with the publication date before creating '$TagName'."
    }
}
else {
    Add-Failure 'CHANGELOG latest version heading was not found.'
}

if (-not [string]::IsNullOrWhiteSpace($TagName)) {
    $tagMatch = [regex]::Match($TagName, '^v(?<version>\d+\.\d+\.\d+(?:-[0-9A-Za-z][0-9A-Za-z.-]*)?)$')
    if (-not $tagMatch.Success) {
        Add-Failure "Tag '$TagName' is not a supported release tag. Use vMAJOR.MINOR.PATCH with an optional prerelease suffix."
    }
    else {
        Assert-Equal $tagMatch.Groups['version'].Value $ExpectedVersion 'Git release tag version'
    }
}

if (-not [string]::IsNullOrWhiteSpace($PackageDirectory)) {
    $packageDirectoryPath = Resolve-RepositoryPath $PackageDirectory
    if (-not (Test-Path -LiteralPath $packageDirectoryPath -PathType Container)) {
        Add-Failure "Package directory was not found: $PackageDirectory"
    }
    else {
        $packages = @(Get-ChildItem -LiteralPath $packageDirectoryPath -Filter '*.nupkg' -File)
        $expectedPackageName = "NetCoreApplicationTemplate.$ExpectedVersion.nupkg"
        $matchingPackages = @($packages | Where-Object { $_.Name -eq $expectedPackageName })
        $driftedPackages = @($packages | Where-Object { $_.Name -ne $expectedPackageName })

        if ($matchingPackages.Count -eq 0) {
            Add-Failure "No generated package named '$expectedPackageName' was found in $PackageDirectory."
        }

        foreach ($package in $driftedPackages) {
            Add-Failure "Generated package filename '$($package.Name)' does not match expected version '$ExpectedVersion'."
        }
    }
}

if ($failures.Count -gt 0) {
    Write-Host 'Version consistency validation failed.'
    foreach ($failure in $failures) {
        Write-Host "::error::$failure"
        Write-Host "- $failure"
    }

    exit 1
}

Write-Host "Version consistency validation passed for version $ExpectedVersion."
