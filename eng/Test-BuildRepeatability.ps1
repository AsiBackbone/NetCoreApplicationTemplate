[CmdletBinding()]
param(
    [string]$RepositoryRoot,

    [ValidateNotNullOrEmpty()]
    [string]$Commit = 'HEAD',

    [string]$WorkRoot,

    [string]$OutputRoot,

    [ValidateNotNullOrEmpty()]
    [string]$Configuration = 'Release',

    [switch]$KeepWorkRoot,

    [switch]$SelfTest
)

# Verifies build repeatability for the OpenSSF Best Practices `build_repeatable` criterion (#777).
#
# The script performs two independent builds of one commit, one after the other, at the same canonical build path.
# Each build starts from a fresh clone, restores in locked mode into its own empty NuGet package cache, and builds the
# solution and packs the template package with ContinuousIntegrationBuild=true and build servers disabled. The script
# then compares SHA-256 hashes. The build path is a declared input, like the SDK, OS and architecture: see the comment
# at the build calls below.
#
# Reproducibility scope (a difference fails the script):
#   - Every project-owned assembly (the assembly named by each project under src/ and tests/) found under the
#     projects' bin/<Configuration> directories, compared bit for bit. Debug symbols are embedded, so the PDB is
#     covered by the assembly hash.
#   - The template package contents: every entry path and entry content of the .nupkg, after normalizing the two
#     NuGet packaging values that are random on every pack (see Get-NormalizedPackageInventory).
#   - The resolved .NET SDK version and the packages.lock.json files of both builds.
#
# Reported but not gated: the raw .nupkg bytes. NuGet writes each zip entry's last-write time from the source file,
# so independent checkouts produce different archive bytes even when every entry is identical.
#
# The script builds committed content only. Uncommitted changes in -RepositoryRoot are not part of either build.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$script:CorePropertiesPattern = '^package/services/metadata/core-properties/[^/]+\.psmdcp$'
$script:CorePropertiesPlaceholder = 'package/services/metadata/core-properties/{core-properties}.psmdcp'
$script:TemplateProject = 'eng/NetCoreApplicationTemplate.Template.csproj'
$script:SolutionFile = 'NetCoreApplicationTemplate.slnx'

function Get-BytesSha256 {
    param([Parameter(Mandatory = $true)][AllowEmptyCollection()][byte[]]$Bytes)

    [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($Bytes)).ToLowerInvariant()
}

function Get-FileSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)

    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function ConvertTo-RelativePath {
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Path
    )

    [System.IO.Path]::GetRelativePath($Root, $Path).Replace('\', '/')
}

function Get-OwnedProjects {
    # Returns every project under src/ and tests/ with its assembly name and project directory (relative to $Root). An
    # explicit <AssemblyName> wins over the project file name, matching the SDK default.
    param([Parameter(Mandatory = $true)][string]$Root)

    $projects = [System.Collections.Generic.List[object]]::new()
    foreach ($folder in @('src', 'tests')) {
        $folderPath = Join-Path $Root $folder
        if (-not (Test-Path -LiteralPath $folderPath -PathType Container)) {
            continue
        }

        foreach ($project in Get-ChildItem -LiteralPath $folderPath -Filter '*.csproj' -File -Recurse) {
            $segments = (ConvertTo-RelativePath -Root $Root -Path $project.FullName) -split '/'
            if ('bin' -in $segments -or 'obj' -in $segments) {
                continue
            }

            [xml]$projectXml = Get-Content -LiteralPath $project.FullName -Raw
            $assemblyName = $project.BaseName
            foreach ($node in @($projectXml.SelectNodes('/Project/PropertyGroup/AssemblyName'))) {
                if (-not [string]::IsNullOrWhiteSpace($node.InnerText)) {
                    $assemblyName = $node.InnerText.Trim()
                }
            }

            $projects.Add([pscustomobject]@{
                    AssemblyName = $assemblyName
                    Directory    = ConvertTo-RelativePath -Root $Root -Path $project.DirectoryName
                })
        }
    }

    , $projects
}

function Get-ProjectAssemblyNames {
    param([Parameter(Mandatory = $true)][string]$Root)

    $names = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $projects = Get-OwnedProjects -Root $Root
    foreach ($project in $projects) {
        [void]$names.Add($project.AssemblyName)
    }

    , $names
}

function Get-MissingProjectOutputs {
    # Returns one entry for each project under src/ and tests/ whose own bin/<Configuration> directory holds no
    # assembly of its name in $Inventory. Without this check, a project that neither build produced (for example, one
    # left out of the solution) would have no inventory record and could not fail the comparison.
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Configuration,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.IDictionary]$Inventory
    )

    $missing = [System.Collections.Generic.List[string]]::new()
    $projects = Get-OwnedProjects -Root $Root
    foreach ($project in $projects) {
        $prefix = "$($project.Directory)/bin/$Configuration/"
        $suffix = "/$($project.AssemblyName).dll"
        $found = $false
        foreach ($path in @($Inventory.Keys)) {
            $text = [string]$path
            if ($text.StartsWith($prefix, [System.StringComparison]::Ordinal) -and
                $text.EndsWith($suffix, [System.StringComparison]::OrdinalIgnoreCase)) {
                $found = $true
                break
            }
        }

        if (-not $found) {
            $missing.Add("$prefix**/$($project.AssemblyName).dll")
        }
    }

    , $missing
}

function Get-SanitizedRemoteUrl {
    # Removes user-info (user names, passwords, tokens) from a URL-style remote, so credentials never reach logs or the
    # Source Link data embedded in assemblies. SCP-style remotes (git@host:path) carry no secret and are left alone.
    param([AllowEmptyString()][string]$Url)

    if ([string]::IsNullOrWhiteSpace($Url)) {
        return ''
    }

    [regex]::Replace($Url.Trim(), '^(?<scheme>[A-Za-z][A-Za-z0-9+.-]*://)[^/@]*@', '${scheme}')
}

function Get-RedactedText {
    # Masks user-info in any URL inside $Text before it is logged or thrown.
    param([AllowEmptyString()][string]$Text)

    [regex]::Replace($Text, '(?<scheme>[A-Za-z][A-Za-z0-9+.-]*://)[^/@\s]*@', '${scheme}***@')
}

function Get-OwnedAssemblyInventory {
    # Hashes every project-owned assembly under src/**/bin/<Configuration> and tests/**/bin/<Configuration>, including
    # the copies one project places in another project's output. Third-party assemblies are out of scope: they come
    # from locked NuGet packages and are not compiled by this repository.
    param(
        [Parameter(Mandatory = $true)][string]$Root,
        [Parameter(Mandatory = $true)][string]$Configuration
    )

    $names = Get-ProjectAssemblyNames -Root $Root
    $inventory = [System.Collections.Generic.SortedDictionary[string, string]]::new([System.StringComparer]::Ordinal)

    foreach ($folder in @('src', 'tests')) {
        $folderPath = Join-Path $Root $folder
        if (-not (Test-Path -LiteralPath $folderPath -PathType Container)) {
            continue
        }

        foreach ($file in Get-ChildItem -LiteralPath $folderPath -Filter '*.dll' -File -Recurse) {
            if (-not $names.Contains($file.BaseName)) {
                continue
            }

            $relativePath = ConvertTo-RelativePath -Root $Root -Path $file.FullName
            $segments = $relativePath -split '/'
            $binIndex = [Array]::IndexOf($segments, 'bin')
            if ($binIndex -lt 0 -or $binIndex + 1 -ge $segments.Length -or $segments[$binIndex + 1] -ne $Configuration) {
                continue
            }

            $inventory[$relativePath] = Get-FileSha256 -Path $file.FullName
        }
    }

    , $inventory
}

function Get-LockFileInventory {
    param([Parameter(Mandatory = $true)][string]$Root)

    $inventory = [System.Collections.Generic.SortedDictionary[string, string]]::new([System.StringComparer]::Ordinal)
    foreach ($file in Get-ChildItem -LiteralPath $Root -Filter 'packages.lock.json' -File -Recurse) {
        $relativePath = ConvertTo-RelativePath -Root $Root -Path $file.FullName
        $segments = $relativePath -split '/'
        if ('bin' -in $segments -or 'obj' -in $segments -or 'artifacts' -in $segments -or $segments[0].StartsWith('.')) {
            continue
        }

        $inventory[$relativePath] = Get-FileSha256 -Path $file.FullName
    }

    , $inventory
}

function Get-NormalizedPackageInventory {
    # Hashes every entry of a .nupkg after normalizing the values NuGet randomizes on each pack:
    #   - the core-properties part is named <random>.psmdcp, so its path is replaced with a placeholder; and
    #   - _rels/.rels references that random name and gives each relationship a random Id, so both are replaced.
    # Entry timestamps are zip metadata, not entry content, so they never reach the hashes.
    param([Parameter(Mandatory = $true)][string]$PackagePath)

    $inventory = [System.Collections.Generic.SortedDictionary[string, string]]::new([System.StringComparer]::Ordinal)
    $archive = [System.IO.Compression.ZipFile]::OpenRead($PackagePath)
    try {
        foreach ($entry in $archive.Entries) {
            if ($entry.FullName.EndsWith('/')) {
                continue
            }

            $stream = $entry.Open()
            try {
                $buffer = [System.IO.MemoryStream]::new()
                $stream.CopyTo($buffer)
                $bytes = $buffer.ToArray()
            }
            finally {
                $stream.Dispose()
            }

            $name = $entry.FullName
            if ($name -match $script:CorePropertiesPattern) {
                $name = $script:CorePropertiesPlaceholder
            }
            elseif ($name -eq '_rels/.rels') {
                $text = [System.Text.Encoding]::UTF8.GetString($bytes)
                $text = [regex]::Replace($text, '/package/services/metadata/core-properties/[^"/]+\.psmdcp', "/$script:CorePropertiesPlaceholder")
                $text = [regex]::Replace($text, '\bId="[^"]*"', 'Id="{relationship-id}"')
                $bytes = [System.Text.Encoding]::UTF8.GetBytes($text)
            }

            if ($inventory.ContainsKey($name)) {
                throw "Package '$PackagePath' contains more than one entry that normalizes to '$name'."
            }

            $inventory[$name] = Get-BytesSha256 -Bytes $bytes
        }
    }
    finally {
        $archive.Dispose()
    }

    , $inventory
}

function Compare-Inventory {
    # Compares two path -> SHA-256 maps. Every path in either map produces one record.
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.IDictionary]$First,
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][System.Collections.IDictionary]$Second
    )

    # Copy into ordinal dictionaries so path lookups behave the same for every IDictionary the caller passes.
    $firstMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
    $secondMap = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::Ordinal)
    $paths = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
    foreach ($key in @($First.Keys)) { $firstMap[[string]$key] = [string]$First[$key]; [void]$paths.Add([string]$key) }
    foreach ($key in @($Second.Keys)) { $secondMap[[string]$key] = [string]$Second[$key]; [void]$paths.Add([string]$key) }

    $records = foreach ($path in $paths) {
        $firstHash = if ($firstMap.ContainsKey($path)) { $firstMap[$path] } else { $null }
        $secondHash = if ($secondMap.ContainsKey($path)) { $secondMap[$path] } else { $null }
        $status = if ($null -eq $firstHash) {
            'MissingFromFirst'
        }
        elseif ($null -eq $secondHash) {
            'MissingFromSecond'
        }
        elseif ($firstHash -ceq $secondHash) {
            'Identical'
        }
        else {
            'Different'
        }

        [pscustomobject][ordered]@{
            path         = $path
            firstSha256  = $firstHash
            secondSha256 = $secondHash
            status       = $status
        }
    }

    , @($records)
}

function Get-RepeatabilityFailures {
    # Returns the reasons the evidence does not show repeatability. An empty list means the builds are repeatable
    # within the declared scope.
    param([Parameter(Mandatory = $true)][object]$Report)

    $failures = [System.Collections.Generic.List[string]]::new()

    if ($Report.builds[0].sdkVersion -ne $Report.builds[1].sdkVersion) {
        $failures.Add("The builds used different .NET SDK versions: '$($Report.builds[0].sdkVersion)' and '$($Report.builds[1].sdkVersion)'.")
    }

    foreach ($build in @($Report.builds)) {
        if ($null -eq $build.PSObject.Properties['missingProjectOutputs']) {
            continue
        }

        foreach ($missing in @($build.missingProjectOutputs)) {
            $failures.Add("Build '$($build.name)' produced no project-owned assembly at '$missing'.")
        }
    }

    $sections = @(
        @{ Name = 'lock file'; Records = @($Report.lockFiles) },
        @{ Name = 'project-owned assembly'; Records = @($Report.assemblies.artifacts) },
        @{ Name = 'template package entry'; Records = @($Report.package.entries) }
    )

    foreach ($section in $sections) {
        if ($section.Records.Count -eq 0) {
            $failures.Add("No $($section.Name) was found to compare.")
            continue
        }

        foreach ($record in $section.Records) {
            if ($record.status -ne 'Identical') {
                $failures.Add("$($section.Name) '$($record.path)': $($record.status).")
            }
        }
    }

    , $failures
}

function Invoke-CheckedCommand {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    $display = Get-RedactedText -Text "$FilePath $($Arguments -join ' ')"
    Write-Host "> $display"
    & $FilePath @Arguments | Out-Host
    if ($LASTEXITCODE -ne 0) {
        throw "'$display' failed with exit code $LASTEXITCODE."
    }
}

function Invoke-IndependentBuild {
    param(
        [Parameter(Mandatory = $true)][string]$Name,
        [Parameter(Mandatory = $true)][string]$SourceRepository,
        [Parameter(Mandatory = $true)][string]$CommitSha,
        [Parameter(Mandatory = $true)][string]$Checkout,
        [Parameter(Mandatory = $true)][string]$EvidenceRoot,
        [AllowEmptyString()][string]$OriginUrl,
        [Parameter(Mandatory = $true)][string]$Configuration
    )

    # $Checkout is the canonical build path shared by both builds. It must not exist: every build starts from a fresh
    # clone. After the build, the checkout moves to $EvidenceRoot so the next build can use the same path.
    if (Test-Path -LiteralPath $Checkout) {
        throw "Build path '$Checkout' already exists; each build must start from a fresh clone."
    }

    $checkout = $Checkout
    $packageCache = Join-Path $EvidenceRoot 'nuget-packages'
    $packageOutput = Join-Path $EvidenceRoot 'template-package'
    New-Item -ItemType Directory -Path $EvidenceRoot -Force | Out-Null

    Write-Host "::group::Independent build '$Name' in $checkout"
    $previousPackageCache = $env:NUGET_PACKAGES
    try {
        Invoke-CheckedCommand -FilePath 'git' -Arguments @('clone', '--quiet', '--no-hardlinks', '--no-checkout', '--', $SourceRepository, $checkout)
        Invoke-CheckedCommand -FilePath 'git' -Arguments @('-C', $checkout, 'checkout', '--quiet', '--detach', $CommitSha)
        if (-not [string]::IsNullOrWhiteSpace($OriginUrl)) {
            # Source Link records the origin URL. Point both clones at the real repository so the recorded URL matches
            # an ordinary checkout instead of the local clone source.
            Invoke-CheckedCommand -FilePath 'git' -Arguments @('-C', $checkout, 'remote', 'set-url', 'origin', $OriginUrl)
        }

        # Each build restores into its own empty package cache, so neither build can reuse the other's packages.
        $env:NUGET_PACKAGES = $packageCache

        Push-Location $checkout
        try {
            $sdkVersion = (& dotnet --version).Trim()
            if ($LASTEXITCODE -ne 0) {
                throw "'dotnet --version' failed in '$checkout'."
            }

            Invoke-CheckedCommand -FilePath 'dotnet' -Arguments @('restore', $script:SolutionFile, '--locked-mode')
            Invoke-CheckedCommand -FilePath 'dotnet' -Arguments @('restore', $script:TemplateProject, '--locked-mode')
            Invoke-CheckedCommand -FilePath 'dotnet' -Arguments @(
                'build', $script:SolutionFile,
                '--configuration', $Configuration,
                '--no-restore',
                '--disable-build-servers',
                '/p:ContinuousIntegrationBuild=true')
            Invoke-CheckedCommand -FilePath 'dotnet' -Arguments @(
                'pack', $script:TemplateProject,
                '--configuration', $Configuration,
                '--no-restore',
                '--disable-build-servers',
                '--output', $packageOutput,
                '/p:ContinuousIntegrationBuild=true')
        }
        finally {
            Pop-Location
        }
    }
    finally {
        $env:NUGET_PACKAGES = $previousPackageCache
        Write-Host '::endgroup::'
    }

    $packages = @(Get-ChildItem -LiteralPath $packageOutput -Filter '*.nupkg' -File | Where-Object { $_.Name -notlike '*.symbols.nupkg' })
    if ($packages.Count -ne 1) {
        throw "Build '$Name' produced $($packages.Count) template package(s) in '$packageOutput'; expected exactly one."
    }

    $assemblyInventory = Get-OwnedAssemblyInventory -Root $checkout -Configuration $Configuration
    $result = [pscustomobject]@{
        Name                  = $Name
        Checkout              = $checkout
        SdkVersion            = $sdkVersion
        PackagePath           = $packages[0].FullName
        AssemblyInventory     = $assemblyInventory
        MissingProjectOutputs = Get-MissingProjectOutputs -Root $checkout -Configuration $Configuration -Inventory $assemblyInventory
        LockFileInventory     = Get-LockFileInventory -Root $checkout
        PackageInventory      = Get-NormalizedPackageInventory -PackagePath $packages[0].FullName
    }

    Move-Item -LiteralPath $checkout -Destination (Join-Path $EvidenceRoot 'checkout')
    $result
}

function Get-StatusCounts {
    param([AllowEmptyCollection()][object[]]$Records)

    $identical = @($Records | Where-Object { $_.status -eq 'Identical' }).Count
    "$identical of $(@($Records).Count) identical"
}

function ConvertTo-MarkdownReport {
    param([Parameter(Mandatory = $true)][object]$Report)

    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('## Build repeatability verification')
    $lines.Add('')
    $lines.Add("**Result:** $($Report.result.ToUpperInvariant())")
    $lines.Add('')
    $lines.Add('| Input | Value |')
    $lines.Add('|:---|:---|')
    $lines.Add("| Commit | ``$($Report.commit)`` |")
    $lines.Add("| Configuration | $($Report.configuration) |")
    $lines.Add("| Operating system | $($Report.operatingSystem) |")
    $lines.Add("| Architecture | $($Report.architecture) |")
    $lines.Add("| Build path (both builds) | ``$($Report.buildPath)`` |")
    $lines.Add("| .NET SDK (first / second) | $($Report.builds[0].sdkVersion) / $($Report.builds[1].sdkVersion) |")
    $lines.Add("| Lock files | $(Get-StatusCounts -Records $Report.lockFiles) |")
    $lines.Add('')
    $lines.Add("### Project-owned assemblies ($(Get-StatusCounts -Records $Report.assemblies.artifacts))")
    $lines.Add('')
    $lines.Add('| Assembly | SHA-256 (first build) | Status |')
    $lines.Add('|:---|:---|:---|')
    foreach ($record in $Report.assemblies.artifacts) {
        $lines.Add("| ``$($record.path)`` | ``$($record.firstSha256)`` | $($record.status) |")
    }

    $lines.Add('')
    $lines.Add('### Template package')
    $lines.Add('')
    $lines.Add("- Normalized entries: $(Get-StatusCounts -Records $Report.package.entries).")
    $lines.Add("- Raw package bytes: $($Report.package.rawResult) (reported, not gated). First ``$($Report.package.firstSha256)``, second ``$($Report.package.secondSha256)``.")
    foreach ($record in @($Report.package.entries | Where-Object { $_.status -ne 'Identical' })) {
        $lines.Add("- ``$($record.path)``: $($record.status)")
    }

    $lines.Add('')
    $lines.Add('### Expected differences outside the scope')
    $lines.Add('')
    foreach ($difference in $Report.expectedDifferences) {
        $lines.Add("- $difference")
    }

    if (@($Report.failures).Count -gt 0) {
        $lines.Add('')
        $lines.Add('### Failures')
        $lines.Add('')
        foreach ($failure in $Report.failures) {
            $lines.Add("- $failure")
        }
    }

    $lines -join [Environment]::NewLine
}

function Invoke-SelfTest {
    $failures = [System.Collections.Generic.List[string]]::new()
    $root = Join-Path ([System.IO.Path]::GetTempPath()) "ncat-repeatability-selftest-$([guid]::NewGuid().ToString('N'))"

    function Assert-SelfTest {
        param([bool]$Condition, [string]$Message)
        if (-not $Condition) {
            $failures.Add($Message)
        }
    }

    function New-TestFile {
        param([string]$Path, [string]$Content)
        New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
        [System.IO.File]::WriteAllText($Path, $Content)
    }

    function New-TestPackage {
        param([string]$Path, [string]$CoreName, [string]$RelationshipId, [datetime]$Timestamp, [string]$ContentText)
        New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
        $archive = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            $entries = [ordered]@{
                '_rels/.rels'                                                 = "<Relationships><Relationship Type=""core"" Target=""/package/services/metadata/core-properties/$CoreName.psmdcp"" Id=""$RelationshipId"" /></Relationships>"
                'Example.nuspec'                                              = '<package><metadata><id>Example</id></metadata></package>'
                "package/services/metadata/core-properties/$CoreName.psmdcp" = '<coreProperties><identifier>Example</identifier></coreProperties>'
                'content/file.txt'                                            = $ContentText
            }
            foreach ($name in $entries.Keys) {
                $entry = $archive.CreateEntry($name)
                $entry.LastWriteTime = [System.DateTimeOffset]::new($Timestamp)
                $writer = [System.IO.StreamWriter]::new($entry.Open())
                try { $writer.Write($entries[$name]) } finally { $writer.Dispose() }
            }
        }
        finally {
            $archive.Dispose()
        }
    }

    try {
        # Inventory comparison statuses.
        $first = [ordered]@{ 'a.dll' = '01'; 'b.dll' = '02'; 'c.dll' = '03' }
        $second = [ordered]@{ 'a.dll' = '01'; 'b.dll' = 'ff'; 'd.dll' = '04' }
        $records = Compare-Inventory -First $first -Second $second
        $statusByPath = @{}
        foreach ($record in $records) { $statusByPath[$record.path] = $record.status }
        Assert-SelfTest ($statusByPath['a.dll'] -eq 'Identical') 'Equal hashes must compare as Identical.'
        Assert-SelfTest ($statusByPath['b.dll'] -eq 'Different') 'Different hashes must compare as Different.'
        Assert-SelfTest ($statusByPath['c.dll'] -eq 'MissingFromSecond') 'A path only in the first build must be MissingFromSecond.'
        Assert-SelfTest ($statusByPath['d.dll'] -eq 'MissingFromFirst') 'A path only in the second build must be MissingFromFirst.'
        $caseRecords = Compare-Inventory -First @{ 'x.dll' = 'abc' } -Second @{ 'x.dll' = 'ABC' }
        Assert-SelfTest ($caseRecords[0].status -eq 'Different') 'Hash comparison must be case-sensitive.'

        # Owned-assembly discovery: project names, AssemblyName overrides, copies, configuration and third-party filters.
        $tree = Join-Path $root 'tree'
        New-TestFile (Join-Path $tree 'src/Foo/Foo.csproj') '<Project Sdk="Microsoft.NET.Sdk"></Project>'
        New-TestFile (Join-Path $tree 'src/Bar/Bar.csproj') '<Project Sdk="Microsoft.NET.Sdk"><PropertyGroup><AssemblyName>Custom.Bar</AssemblyName></PropertyGroup></Project>'
        New-TestFile (Join-Path $tree 'tests/Foo.Tests/Foo.Tests.csproj') '<Project Sdk="Microsoft.NET.Sdk"></Project>'
        New-TestFile (Join-Path $tree 'src/Foo/bin/Release/net10.0/Foo.dll') 'foo'
        New-TestFile (Join-Path $tree 'src/Foo/bin/Release/net10.0/ThirdParty.dll') 'third-party'
        New-TestFile (Join-Path $tree 'src/Foo/bin/Debug/net10.0/Foo.dll') 'debug'
        New-TestFile (Join-Path $tree 'src/Foo/obj/Release/net10.0/Foo.dll') 'intermediate'
        New-TestFile (Join-Path $tree 'src/Bar/bin/Release/net10.0/Custom.Bar.dll') 'bar'
        New-TestFile (Join-Path $tree 'src/Bar/bin/Release/net10.0/Bar.dll') 'not-owned'
        New-TestFile (Join-Path $tree 'tests/Foo.Tests/bin/Release/net10.0/Foo.Tests.dll') 'tests'
        New-TestFile (Join-Path $tree 'tests/Foo.Tests/bin/Release/net10.0/Foo.dll') 'foo'
        $owned = Get-OwnedAssemblyInventory -Root $tree -Configuration 'Release'
        $expected = @(
            'src/Bar/bin/Release/net10.0/Custom.Bar.dll',
            'src/Foo/bin/Release/net10.0/Foo.dll',
            'tests/Foo.Tests/bin/Release/net10.0/Foo.Tests.dll',
            'tests/Foo.Tests/bin/Release/net10.0/Foo.dll')
        Assert-SelfTest ((@($owned.Keys) -join '|') -eq ($expected -join '|')) "Owned assemblies were '$(@($owned.Keys) -join ', ')'; expected '$($expected -join ', ')'."
        $noneMissing = Get-MissingProjectOutputs -Root $tree -Configuration 'Release' -Inventory $owned
        Assert-SelfTest ($noneMissing.Count -eq 0) "No project output should be missing; found '$($noneMissing -join ', ')'."

        # A project that no build produced must be reported, even when another project's bin holds a copy of it.
        New-TestFile (Join-Path $tree 'src/Omitted/Omitted.csproj') '<Project Sdk="Microsoft.NET.Sdk"></Project>'
        New-TestFile (Join-Path $tree 'tests/Foo.Tests/bin/Release/net10.0/Omitted.dll') 'stale-copy'
        $ownedWithOmitted = Get-OwnedAssemblyInventory -Root $tree -Configuration 'Release'
        $missingOutputs = Get-MissingProjectOutputs -Root $tree -Configuration 'Release' -Inventory $ownedWithOmitted
        Assert-SelfTest (($missingOutputs -join '|') -eq 'src/Omitted/bin/Release/**/Omitted.dll') "A project without its own output must be missing; found '$($missingOutputs -join ', ')'."

        # Credentials in remote URLs never reach Source Link or logs.
        Assert-SelfTest ((Get-SanitizedRemoteUrl 'https://user:ghp_secret@github.com/AsiBackbone/Repo.git') -eq 'https://github.com/AsiBackbone/Repo.git') 'User-info must be removed from an HTTPS remote.'
        Assert-SelfTest ((Get-SanitizedRemoteUrl 'https://x-access-token@github.com/AsiBackbone/Repo') -eq 'https://github.com/AsiBackbone/Repo') 'A bare token must be removed from an HTTPS remote.'
        Assert-SelfTest ((Get-SanitizedRemoteUrl 'https://github.com/AsiBackbone/Repo') -eq 'https://github.com/AsiBackbone/Repo') 'A remote without user-info must be unchanged.'
        Assert-SelfTest ((Get-SanitizedRemoteUrl 'git@github.com:AsiBackbone/Repo.git') -eq 'git@github.com:AsiBackbone/Repo.git') 'An SCP-style remote must be unchanged.'
        $redacted = Get-RedactedText 'git -C c remote set-url origin https://user:ghp_secret@github.com/AsiBackbone/Repo'
        Assert-SelfTest (($redacted -notmatch 'ghp_secret') -and ($redacted -match 'https://\*\*\*@github\.com')) "Logged commands must mask user-info; got '$redacted'."

        # Package normalization: random core-properties names, relationship Ids and timestamps are not differences.
        $packageA = Join-Path $root 'a/Example.1.0.0.nupkg'
        $packageB = Join-Path $root 'b/Example.1.0.0.nupkg'
        $packageC = Join-Path $root 'c/Example.1.0.0.nupkg'
        New-TestPackage -Path $packageA -CoreName '0f1e2d3c4b5a69788796a5b4c3d2e1f0' -RelationshipId 'R1A2B3C4D5E6F7081' -Timestamp ([datetime]'2026-01-01T00:00:00') -ContentText 'same'
        New-TestPackage -Path $packageB -CoreName 'aabbccddeeff00112233445566778899' -RelationshipId 'R99887766554433AA' -Timestamp ([datetime]'2026-06-15T12:34:56') -ContentText 'same'
        New-TestPackage -Path $packageC -CoreName 'aabbccddeeff00112233445566778899' -RelationshipId 'R99887766554433AA' -Timestamp ([datetime]'2026-01-01T00:00:00') -ContentText 'changed'
        Assert-SelfTest ((Get-FileSha256 $packageA) -ne (Get-FileSha256 $packageB)) 'The test packages must differ in raw bytes.'
        $normalized = Compare-Inventory -First (Get-NormalizedPackageInventory $packageA) -Second (Get-NormalizedPackageInventory $packageB)
        Assert-SelfTest (@($normalized | Where-Object { $_.status -ne 'Identical' }).Count -eq 0) 'Packages that differ only in random packaging values and timestamps must normalize to identical entries.'
        Assert-SelfTest (@($normalized).Count -eq 4) "Normalized packages must keep every entry; found $(@($normalized).Count)."
        $changed = Compare-Inventory -First (Get-NormalizedPackageInventory $packageA) -Second (Get-NormalizedPackageInventory $packageC)
        $changedPaths = @($changed | Where-Object { $_.status -ne 'Identical' } | ForEach-Object { $_.path })
        Assert-SelfTest (($changedPaths -join '|') -eq 'content/file.txt') "A changed package entry must be the only difference; found '$($changedPaths -join ', ')'."

        # Gate evaluation.
        $identicalRecord = [pscustomobject]@{ path = 'x'; status = 'Identical' }
        $passingReport = [pscustomobject]@{
            builds     = @([pscustomobject]@{ sdkVersion = '10.0.400' }, [pscustomobject]@{ sdkVersion = '10.0.400' })
            lockFiles  = @($identicalRecord)
            assemblies = [pscustomobject]@{ artifacts = @($identicalRecord) }
            package    = [pscustomobject]@{ entries = @($identicalRecord) }
        }
        Assert-SelfTest ((Get-RepeatabilityFailures -Report $passingReport).Count -eq 0) 'Identical evidence must pass.'

        $differentAssembly = $passingReport.PSObject.Copy()
        $differentAssembly.assemblies = [pscustomobject]@{ artifacts = @([pscustomobject]@{ path = 'x'; status = 'Different' }) }
        Assert-SelfTest ((Get-RepeatabilityFailures -Report $differentAssembly).Count -eq 1) 'A different assembly must fail.'

        $noAssemblies = $passingReport.PSObject.Copy()
        $noAssemblies.assemblies = [pscustomobject]@{ artifacts = @() }
        Assert-SelfTest ((Get-RepeatabilityFailures -Report $noAssemblies).Count -eq 1) 'An empty assembly comparison must fail.'

        $differentSdk = $passingReport.PSObject.Copy()
        $differentSdk.builds = @([pscustomobject]@{ sdkVersion = '10.0.400' }, [pscustomobject]@{ sdkVersion = '10.0.401' })
        Assert-SelfTest ((Get-RepeatabilityFailures -Report $differentSdk).Count -eq 1) 'Different SDK versions must fail.'

        $missingPackageEntry = $passingReport.PSObject.Copy()
        $missingPackageEntry.package = [pscustomobject]@{ entries = @([pscustomobject]@{ path = 'content/x'; status = 'MissingFromSecond' }) }
        Assert-SelfTest ((Get-RepeatabilityFailures -Report $missingPackageEntry).Count -eq 1) 'A missing package entry must fail.'

        $missingProject = $passingReport.PSObject.Copy()
        $missingProject.builds = @(
            [pscustomobject]@{ name = 'first'; sdkVersion = '10.0.400'; missingProjectOutputs = @('src/Omitted/bin/Release/**/Omitted.dll') },
            [pscustomobject]@{ name = 'second'; sdkVersion = '10.0.400'; missingProjectOutputs = @('src/Omitted/bin/Release/**/Omitted.dll') })
        Assert-SelfTest ((Get-RepeatabilityFailures -Report $missingProject).Count -eq 2) 'A project output missing from both builds must fail even when every compared assembly is identical.'
    }
    finally {
        if (Test-Path -LiteralPath $root) {
            Remove-Item -LiteralPath $root -Recurse -Force
        }
    }

    if ($failures.Count -gt 0) {
        throw "Build repeatability self-test failed:`n$($failures -join [Environment]::NewLine)"
    }

    Write-Host 'Build repeatability self-test passed.'
}

if ($SelfTest) {
    Invoke-SelfTest
    return
}

if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) {
    $RepositoryRoot = (& git -C (Join-Path $PSScriptRoot '..') rev-parse --show-toplevel).Trim()
    if ($LASTEXITCODE -ne 0) {
        throw 'Could not locate the repository root.'
    }
}

$RepositoryRoot = (Resolve-Path -LiteralPath $RepositoryRoot).Path
$commitSha = (& git -C $RepositoryRoot rev-parse --verify "$Commit^{commit}").Trim()
if ($LASTEXITCODE -ne 0) {
    throw "Could not resolve commit '$Commit' in '$RepositoryRoot'."
}

$originUrl = (& git -C $RepositoryRoot remote get-url origin 2>$null)
if ($LASTEXITCODE -ne 0) {
    $originUrl = ''
}

# Source Link embeds the origin URL in every assembly, so strip any credentials before the clones use it.
$originUrl = Get-SanitizedRemoteUrl -Url $originUrl

if ([string]::IsNullOrWhiteSpace($OutputRoot)) {
    $OutputRoot = Join-Path $RepositoryRoot 'artifacts/build-repeatability'
}

$createdWorkRoot = $false
if ([string]::IsNullOrWhiteSpace($WorkRoot)) {
    $WorkRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ncat-repeatability-$([guid]::NewGuid().ToString('N'))"
}

if (Test-Path -LiteralPath $WorkRoot) {
    if (@(Get-ChildItem -LiteralPath $WorkRoot -Force).Count -gt 0) {
        throw "-WorkRoot '$WorkRoot' must not exist or must be empty."
    }
}
else {
    New-Item -ItemType Directory -Path $WorkRoot | Out-Null
    $createdWorkRoot = $true
}

$WorkRoot = (Resolve-Path -LiteralPath $WorkRoot).Path

try {
    # Both builds use the same canonical build path, one after the other, each from a fresh clone with its own empty
    # NuGet cache. The build path is a declared input: the Razor source generator writes the absolute path of each
    # .cshtml file into its generated C# (#line and #pragma checksum), and Roslyn embeds generated sources in the PDB,
    # which DebugType=embedded places inside the assembly. PathMap does not rewrite that embedded text. xunit.v3 also
    # derives the namespace of its generated test entry point from the project path.
    $buildPath = Join-Path $WorkRoot 'build/NetCoreApplicationTemplate'
    $firstBuild = Invoke-IndependentBuild -Name 'first' -SourceRepository $RepositoryRoot -CommitSha $commitSha `
        -Checkout $buildPath -EvidenceRoot (Join-Path $WorkRoot 'first') -OriginUrl $originUrl -Configuration $Configuration
    $secondBuild = Invoke-IndependentBuild -Name 'second' -SourceRepository $RepositoryRoot -CommitSha $commitSha `
        -Checkout $buildPath -EvidenceRoot (Join-Path $WorkRoot 'second') -OriginUrl $originUrl -Configuration $Configuration

    $assemblyRecords = Compare-Inventory -First $firstBuild.AssemblyInventory -Second $secondBuild.AssemblyInventory
    $lockFileRecords = Compare-Inventory -First $firstBuild.LockFileInventory -Second $secondBuild.LockFileInventory
    $packageRecords = Compare-Inventory -First $firstBuild.PackageInventory -Second $secondBuild.PackageInventory

    $firstPackageSha = Get-FileSha256 -Path $firstBuild.PackagePath
    $secondPackageSha = Get-FileSha256 -Path $secondBuild.PackagePath

    $report = [pscustomobject][ordered]@{
        schemaVersion       = 1
        criterion           = 'OpenSSF Best Practices build_repeatable'
        generatedAtUtc      = [DateTimeOffset]::UtcNow.ToString('o')
        commit              = $commitSha
        configuration       = $Configuration
        operatingSystem     = [System.Runtime.InteropServices.RuntimeInformation]::OSDescription
        architecture        = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
        buildPath           = $buildPath
        result              = 'pending'
        builds              = @(
            foreach ($build in @($firstBuild, $secondBuild)) {
                [pscustomobject][ordered]@{
                    name                  = $build.Name
                    sdkVersion            = $build.SdkVersion
                    missingProjectOutputs = @($build.MissingProjectOutputs)
                    packageFile = [System.IO.Path]::GetFileName($build.PackagePath)
                }
            }
        )
        lockFiles           = $lockFileRecords
        assemblies          = [pscustomobject][ordered]@{
            scope     = "Assemblies named by each project under src/ and tests/, in bin/$Configuration, compared bit for bit."
            artifacts = $assemblyRecords
        }
        package             = [pscustomobject][ordered]@{
            scope        = 'Every template package entry path and content, after normalizing the random core-properties part name and relationship Ids.'
            firstSha256  = $firstPackageSha
            secondSha256 = $secondPackageSha
            rawResult    = if ($firstPackageSha -ceq $secondPackageSha) { 'Identical' } else { 'Different' }
            entries      = $packageRecords
        }
        expectedDifferences = @(
            'Raw .nupkg bytes: NuGet stores each zip entry''s last-write time from the checked-out file and gives every pack a random core-properties part name and relationship Ids. Entry contents are compared instead.',
            'Build path: ProjectTemplate.Web.dll embeds Razor-generated sources that contain absolute .cshtml paths, and ProjectTemplate.Web.Tests.dll contains an xunit.v3 entry point whose generated namespace is derived from the project path. A rebuild at a different path therefore produces different bytes for those assemblies. Both builds use the same build path, which is part of the declared build environment.',
            'Package signing, Sigstore bundles, SBOMs and release provenance are produced after the build by the release workflows. They contain signing times, certificates and transparency-log entries and are not build outputs.',
            'Third-party assemblies copied from NuGet packages are not compiled by this repository; the locked package versions are compared through packages.lock.json instead.',
            'Build logs, obj/ intermediates and test results are not distributed and are not compared.'
        )
        failures            = @()
    }

    $failures = Get-RepeatabilityFailures -Report $report
    $report.failures = @($failures)
    $report.result = if ($failures.Count -eq 0) { 'pass' } else { 'fail' }

    New-Item -ItemType Directory -Path $OutputRoot -Force | Out-Null
    $jsonPath = Join-Path $OutputRoot 'build-repeatability-report.json'
    $markdownPath = Join-Path $OutputRoot 'build-repeatability-report.md'
    $report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $jsonPath -Encoding utf8NoBOM
    $markdown = ConvertTo-MarkdownReport -Report $report
    Set-Content -LiteralPath $markdownPath -Value $markdown -Encoding utf8NoBOM

    if (-not [string]::IsNullOrWhiteSpace($env:GITHUB_STEP_SUMMARY)) {
        Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $markdown -Encoding utf8NoBOM
    }

    Write-Host $markdown
    Write-Host "Report written to '$jsonPath' and '$markdownPath'."

    if ($failures.Count -gt 0) {
        throw "Build repeatability verification failed:`n$($failures -join [Environment]::NewLine)"
    }

    Write-Host "Build repeatability verified: $(Get-StatusCounts -Records $assemblyRecords) project-owned assemblies, $(Get-StatusCounts -Records $packageRecords) normalized template package entries."
}
finally {
    if ($createdWorkRoot -and -not $KeepWorkRoot -and (Test-Path -LiteralPath $WorkRoot)) {
        Remove-Item -LiteralPath $WorkRoot -Recurse -Force
    }
}
