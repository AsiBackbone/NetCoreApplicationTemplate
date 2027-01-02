[CmdletBinding()]
param(
    [string]$SiteDirectory,
    [switch]$SelfTest
)

# Checks the built DocFX site for publication defects that the strict DocFX build, the offline link check and the
# landing-page validator do not report. docs/articles/documentation-publication-checks.md maps each risk to its check.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
$siteBaseUri = [Uri]'https://asibackbone.github.io/NetCoreApplicationTemplate/'

# Generator-produced reports copied under the site have their own markup and navigation.
$generatorReportDirectories = @('coverage', 'mutation')

# Schemes a published link may use. Everything else (javascript:, data:, vbscript:, file:, http:, ...) is rejected.
$allowedLinkSchemes = @('https', 'mailto')

# HTML elements a published page may contain. Anything else is usually an unescaped type name, such as List<string>
# outside a code span, which a browser hides. <object>, <embed>, <applet> and <base> are left out on purpose.
$allowedElements = [System.Collections.Generic.HashSet[string]]::new([string[]]@(
    'a', 'abbr', 'address', 'area', 'article', 'aside', 'audio', 'b', 'bdi', 'bdo', 'blockquote', 'body', 'br', 'button'
    'caption', 'cite', 'code', 'col', 'colgroup', 'data', 'datalist', 'dd', 'del', 'details', 'dfn', 'dialog', 'div'
    'dl', 'dt', 'em', 'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'head'
    'header', 'hgroup', 'hr', 'html', 'i', 'iframe', 'img', 'input', 'ins', 'kbd', 'label', 'legend', 'li', 'link'
    'main', 'map', 'mark', 'menu', 'meta', 'meter', 'nav', 'noscript', 'ol', 'optgroup', 'option', 'output', 'p'
    'picture', 'pre', 'progress', 'q', 'rp', 'rt', 'ruby', 's', 'samp', 'script', 'search', 'section', 'select', 'slot'
    'small', 'source', 'span', 'strong', 'style', 'sub', 'summary', 'sup', 'table', 'tbody', 'td', 'template'
    'textarea', 'tfoot', 'th', 'thead', 'time', 'title', 'tr', 'track', 'u', 'ul', 'var', 'video', 'wbr'
))

# Attributes that load a resource or submit a form, which the Content Security Policy limits to the site's own origin.
# Validate-LandingPage.ps1 already checks <script src>.
$sameOriginAttributes = @{
    'img' = @('src', 'srcset')
    'source' = @('src', 'srcset')
    'iframe' = @('src')
    'video' = @('src', 'poster')
    'audio' = @('src')
    'track' = @('src')
    'input' = @('src', 'formaction')
    'button' = @('formaction')
    'form' = @('action')
}
$resourceLinkRelations = @('stylesheet', 'icon', 'apple-touch-icon', 'manifest', 'preload', 'modulepreload')

$ignoreCase = [Text.RegularExpressions.RegexOptions]::IgnoreCase
$attributesPattern = '(?<attributes>(?:"[^"]*"|''[^'']*''|[^''">])*)'
# Comments are dropped; script, style, title and textarea bodies are text, not markup.
$tokenPattern = "<!--[\s\S]*?(?:-->|\z)|<(?<name>script|style|title|textarea)(?=[\s/>])$attributesPattern>(?<body>[\s\S]*?)</\k<name>\s*>|<(?<name>[A-Za-z][^\s/>]*)$attributesPattern>"
$attributePattern = '(?<name>[^\s"''>/=]+)(?:\s*=\s*(?:"(?<value>[^"]*)"|''(?<value>[^'']*)''|(?<value>[^\s"''=<>`]+)))?'

function Get-HtmlElements {
    param([AllowEmptyString()][string]$Content)

    foreach ($token in [regex]::Matches($Content, $tokenPattern, $ignoreCase)) {
        if (-not $token.Groups['name'].Success) {
            continue
        }

        $attributes = @{}
        foreach ($match in [regex]::Matches($token.Groups['attributes'].Value, $attributePattern)) {
            $name = $match.Groups['name'].Value.ToLowerInvariant()
            if (-not $attributes.ContainsKey($name)) {
                $attributes[$name] = [System.Net.WebUtility]::HtmlDecode($match.Groups['value'].Value)
            }
        }

        [pscustomobject]@{
            Name = $token.Groups['name'].Value.ToLowerInvariant()
            Attributes = $attributes
            Body = $token.Groups['body'].Value
        }
    }
}

# Returns the scheme a browser would use, or '' for a relative URL. Browsers ignore control characters and whitespace.
function Get-UrlScheme {
    param([AllowEmptyString()][string]$Url)

    $match = [regex]::Match([regex]::Replace($Url, '[\x00-\x20]', ''), '^(?<scheme>[A-Za-z][A-Za-z0-9+.-]*):')
    return $match.Success ? $match.Groups['scheme'].Value.ToLowerInvariant() : ''
}

# Returns the site-relative file and fragment a URL publishes to, or $null when it leaves the site.
function Resolve-SiteTarget {
    param([string]$Url, [string]$PagePath)

    $uri = $null
    if ((Get-UrlScheme $Url) -notin '', 'https' -or
        -not [Uri]::TryCreate([Uri]::new($siteBaseUri, $PagePath), $Url, [ref]$uri) -or
        -not $siteBaseUri.IsBaseOf($uri)) {
        return $null
    }

    $path = [Uri]::UnescapeDataString($uri.AbsolutePath.Substring($siteBaseUri.AbsolutePath.Length))
    if ($path.Length -eq 0 -or $path.EndsWith('/')) {
        $path += 'index.html'
    }

    return [pscustomobject]@{
        Path = $path
        Fragment = [Uri]::UnescapeDataString($uri.Fragment.TrimStart('#'))
    }
}

function Test-Link {
    param([AllowEmptyString()][string]$Url, [string]$Source, [System.Collections.Generic.List[string]]$Errors)

    $trimmed = $Url.Trim()
    $scheme = Get-UrlScheme $trimmed
    if ($trimmed.Length -eq 0) {
        $Errors.Add("$Source has a link with an empty destination.")
    }
    elseif ($scheme -and $allowedLinkSchemes -notcontains $scheme) {
        $Errors.Add("$Source links to '$trimmed'; published links may use only: $($allowedLinkSchemes -join ', ').")
    }
    elseif ($trimmed -match '^[/\\]') {
        $Errors.Add("$Source links to '$trimmed', which leaves $($siteBaseUri.AbsolutePath) once published; use a relative path or a full https URL.")
    }
}

function Test-SameOriginUrl {
    param([string]$Url, [string]$Element, [string]$Source, [System.Collections.Generic.List[string]]$Errors)

    $trimmed = $Url.Trim()
    if ($Element -in 'img', 'source' -and (Get-UrlScheme $trimmed) -eq 'data') {
        return
    }

    $uri = $null
    $sameOrigin = [Uri]::TryCreate($siteBaseUri, $trimmed, [ref]$uri) -and
        $uri.GetLeftPart([UriPartial]::Authority) -eq $siteBaseUri.GetLeftPart([UriPartial]::Authority)
    if (-not $sameOrigin) {
        $Errors.Add("$Source uses '$trimmed' in <$Element>, which the Content Security Policy blocks; publish the file with the site.")
    }
}

function Test-StructuredData {
    param([string]$Json, [string]$Source, [System.Collections.Generic.List[string]]$Errors)

    if ($Json.Contains('<')) {
        $Errors.Add("$Source has an unescaped '<' in its structured data, which can end the script element early.")
        return
    }

    try {
        # ConvertFrom-Json accepts empty input, comments and trailing commas.
        [System.Text.Json.JsonDocument]::Parse($Json).Dispose()
    }
    catch {
        $Errors.Add("$Source has structured data that is not valid JSON.")
    }
}

function Get-NavigationLinks {
    param([string]$TocJson)

    $pending = [System.Collections.Generic.Stack[object]]::new()
    $pending.Push((ConvertFrom-Json -InputObject $TocJson))
    while ($pending.Count -gt 0) {
        $node = $pending.Pop()
        if ($node.PSObject.Properties['href']) { [string]$node.href }
        if ($node.PSObject.Properties['items']) {
            foreach ($child in $node.items) { $pending.Push($child) }
        }
    }
}

function Get-SrcsetUrls {
    param([string]$Value)

    # Commas inside a URL (including data URLs) are content. A trailing comma
    # or the comma after a width/density descriptor ends the candidate.
    $position = 0
    $token = [regex]'\G[,\s]*(?<url>[^,\s]\S*)'
    while ($position -lt $Value.Length) {
        $match = $token.Match($Value, $position)
        if (-not $match.Success) { break }
        $url = $match.Groups['url'].Value
        $position += $match.Length
        $url.TrimEnd(',')
        if (-not $url.EndsWith(',')) {
            $comma = $Value.IndexOf(',', $position)
            if ($comma -lt 0) { break }
            $position = $comma + 1
        }
    }
}

function Test-PublishedSite {
    param([string]$SiteRoot, [System.Collections.Generic.List[string]]$Errors)

    # Ordinal, so a wrong-case link fails on every platform, as it does on GitHub Pages.
    $files = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($file in Get-ChildItem -LiteralPath $SiteRoot -Recurse -File) {
        [void]$files.Add([System.IO.Path]::GetRelativePath($SiteRoot, $file.FullName).Replace('\', '/'))
    }

    $published = @($files | Where-Object { $generatorReportDirectories -notcontains $_.Split('/')[0] } | Sort-Object)
    $documents = [System.Collections.Generic.List[string]]::new()
    $linked = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $absoluteLinks = [System.Collections.Generic.List[object]]::new()
    $anchors = [System.Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)

    foreach ($path in $published | Where-Object { $_ -match '(^|/)toc\.json$' }) {
        foreach ($href in Get-NavigationLinks (Get-Content -LiteralPath (Join-Path $SiteRoot $path) -Raw)) {
            Test-Link $href $path $Errors
            $target = Resolve-SiteTarget $href $path
            if ($target) {
                [void]$linked.Add($target.Path)
                if (Get-UrlScheme $href) {
                    $absoluteLinks.Add([pscustomobject]@{ Source = $path; Url = $href; Target = $target })
                }
            }
        }
    }

    foreach ($path in $published | Where-Object { $_.EndsWith('.html') }) {
        $content = Get-Content -LiteralPath (Join-Path $SiteRoot $path) -Raw
        # toc.html files are fragments that repeat toc.json, so they are not pages a reader needs a link to.
        if ($content -match '(?i)<html[\s>]') { $documents.Add($path) }

        $pageAnchors = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $anchors[$path] = $pageAnchors
        $unknownElements = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)

        foreach ($element in Get-HtmlElements $content) {
            $attributes = $element.Attributes
            if (-not $allowedElements.Contains($element.Name)) { [void]$unknownElements.Add($element.Name) }
            if ($attributes.ContainsKey('id')) { [void]$pageAnchors.Add($attributes['id']) }

            if ($element.Name -in 'a', 'area' -and $attributes.ContainsKey('href')) {
                $href = $attributes['href']
                Test-Link $href $path $Errors
                $target = Resolve-SiteTarget $href $path
                if ($target) {
                    if ($target.Path -cne $path) { [void]$linked.Add($target.Path) }
                    # DocFX and the offline link check already resolve relative links.
                    if (Get-UrlScheme $href) {
                        $absoluteLinks.Add([pscustomobject]@{ Source = $path; Url = $href; Target = $target })
                    }
                }
            }
            elseif ($element.Name -eq 'title' -and $element.Body.Contains('<')) {
                $Errors.Add("$path has an unescaped '<' in its <title>.")
            }
            elseif ($element.Name -eq 'script' -and $attributes['type'] -eq 'application/ld+json') {
                Test-StructuredData $element.Body $path $Errors
            }
            elseif ($element.Name -eq 'meta' -and "$($attributes['http-equiv'])".Trim() -eq 'refresh') {
                $Errors.Add("$path redirects with <meta http-equiv=`"refresh`">; keep a page with a visible link instead.")
            }

            if ($element.Name -eq 'link' -and $attributes.ContainsKey('href') -and
                @("$($attributes['rel'])" -split '\s+' | Where-Object { $resourceLinkRelations -contains $_ }).Count -gt 0) {
                Test-SameOriginUrl $attributes['href'] 'link' $path $Errors
            }

            foreach ($name in $sameOriginAttributes[$element.Name] ?? @()) {
                if (-not $attributes.ContainsKey($name)) { continue }
                $urls = if ($name -eq 'srcset') {
                    Get-SrcsetUrls $attributes[$name]
                }
                else { @($attributes[$name]) }

                foreach ($url in $urls) { Test-SameOriginUrl $url $element.Name $path $Errors }
            }
        }

        foreach ($name in $unknownElements) {
            $Errors.Add("$path contains <$name>, which is not an allowed HTML element; put type names in a code span or escape '<' as &lt;.")
        }
    }

    if ($documents.Count -eq 0) {
        $Errors.Add('The site has no HTML documents to check.')
        return
    }

    foreach ($link in $absoluteLinks) {
        $target = $link.Target
        if (-not $files.Contains($target.Path)) {
            $Errors.Add("$($link.Source) links to '$($link.Url)', but the site does not publish $($target.Path).")
        }
        elseif ($target.Fragment -and $anchors.ContainsKey($target.Path) -and
            -not $anchors[$target.Path].Contains($target.Fragment)) {
            $Errors.Add("$($link.Source) links to '$($link.Url)', but $($target.Path) has no '$($target.Fragment)' anchor.")
        }
    }

    foreach ($path in $documents) {
        if ($path -cne 'index.html' -and -not $linked.Contains($path)) {
            $Errors.Add("$path is published, but no navigation entry or other page links to it.")
        }
    }

    Write-Host "Checked $($documents.Count) published page(s) and their navigation."
}

function Invoke-SelfTest {
    $page = '<!DOCTYPE html><html lang="en"><head><title>{0}</title><link rel="stylesheet" href="public/main.css"><script type="application/ld+json">{1}</script></head><body><form action="https://asibackbone.github.io/search/"></form><article>{2}</article></body></html>'
    $toc = '{"items":[{"name":"Guides","items":[{"name":"Guide","href":"guide.html"},{"name":"Source","href":"https://github.com/AsiBackbone"}]}]}'
    $base = 'https://asibackbone.github.io/NetCoreApplicationTemplate'

    # Each case is a defect and its correction, in the form DocFX 2.81.0 renders it. The defect must report an error
    # that matches Error, and nothing else; the correction must pass.
    $cases = @(
        @{ Name = 'missing published navigation page'; Error = 'does not publish nope.html'
           Toc = $toc.Replace('https://github.com/AsiBackbone', "$base/nope.html"); FixedToc = $toc }
        @{ Name = 'missing navigation fragment'; Error = "has no 'nope' anchor"
           Toc = $toc.Replace('guide.html', "$base/guide.html#nope"); FixedToc = $toc.Replace('guide.html', "$base/guide.html#top") }
        @{ Name = 'compact srcset with a remote second image'; Error = 'Content Security Policy blocks'
           Body = '<img srcset="images/x.svg 1x,https://example.com/x.svg 2x">'
           Fixed = '<img srcset="data:image/png;base64,AAAA 1x,images/x.svg 2x">' }
        @{ Name = 'structured data with trailing comma'; Error = 'not valid JSON'
           Json = '{"name":"Home",}'; FixedJson = '{"name":"Home"}' }
        @{ Name = 'empty structured data'; Error = 'not valid JSON'
           Json = ''; FixedJson = '{}' }
        @{ Name = 'page missing from navigation'; Error = 'no navigation entry or other page links to it'
           Toc = $toc.Replace('guide.html', 'https://example.com/'); FixedToc = $toc }
        @{ Name = 'javascript: URL in navigation'; Error = 'published links may use only'
           Toc = $toc.Replace('https://github.com/AsiBackbone', 'javascript:alert(1)'); FixedToc = $toc }
        @{ Name = 'root-relative link'; Error = 'once published'
           Body = '<a href="/README.md">x</a>'; Fixed = '<a href="guide.html">x</a>' }
        @{ Name = 'protocol-relative link'; Error = 'once published'
           Body = '<a href="//example.com/x">x</a>'; Fixed = '<a href="https://example.com/x">x</a>' }
        @{ Name = 'empty link'; Error = 'empty destination'
           Body = '<a href="">x</a>'; Fixed = '<a href="#top">x</a>' }
        @{ Name = 'published URL of a missing page'; Error = 'does not publish nope.html'
           Body = "<a href=`"$base/nope.html`">x</a>"; Fixed = "<a href=`"$base/guide.html`">x</a>" }
        @{ Name = 'published URL with the wrong case'; Error = 'does not publish Guide.html'
           Body = "<a href=`"$base/Guide.html`">x</a>"; Fixed = "<a href=`"$base/guide.html`">x</a>" }
        @{ Name = 'published URL with a missing anchor'; Error = "has no 'nope' anchor"
           Body = "<a href=`"$base/guide.html#nope`">x</a>"; Fixed = "<a href=`"$base/guide.html#top`">x</a>" }
        @{ Name = 'image from another origin'; Error = 'Content Security Policy blocks'
           Body = '<img src="https://img.shields.io/badge/x.svg" alt="x">'; Fixed = '<img src="images/x.svg" alt="x">' }
        @{ Name = 'srcset image from another origin'; Error = 'Content Security Policy blocks'
           Body = '<img src="images/x.svg" srcset="images/x.svg 1x, https://example.com/x.svg 2x" alt="x">'
           Fixed = '<img src="images/x.svg" srcset="images/x.svg 1x, data:image/svg+xml;base64,PHN2Zy8+ 2x" alt="x">' }
        @{ Name = 'frame from another origin'; Error = 'Content Security Policy blocks'
           Body = '<iframe src="https://example.com/"></iframe>'; Fixed = '<a href="https://example.com/">x</a>' }
        @{ Name = 'unescaped generic type'; Error = 'contains <appoptions>'
           Body = 'IOptions<appoptions> here</appoptions>'; Fixed = '<code>IOptions&lt;AppOptions&gt;</code> here' }
        @{ Name = 'unescaped title'; Error = 'in its <title>'
           Title = 'Interface IStore<TKey>'; FixedTitle = 'Interface IStore&lt;TKey&gt;' }
        @{ Name = 'unescaped structured data'; Error = 'end the script element early'
           Json = '{"name":"IStore<TKey>"}'; FixedJson = '{"name":"IStore\u003cTKey\u003e"}' }
        @{ Name = 'invalid structured data'; Error = 'not valid JSON'
           Json = '{"name":"A "quoted" name"}'; FixedJson = '{"name":"A \"quoted\" name"}' }
        @{ Name = 'data: link'; Error = 'published links may use only'
           Body = '<a href="data:text/html,x">x</a>'; Fixed = '<code>data:text/html,x</code>' }
        @{ Name = 'vbscript: link split by an encoded tab'; Error = 'published links may use only'
           Body = '<a href="vb&#9;script:x">x</a>'; Fixed = '<!-- <a href="vbscript:x"> -->' }
        @{ Name = 'file: link'; Error = 'published links may use only'
           Body = '<a href="file:///C:/x.txt">x</a>'; Fixed = '<a href="mailto:docs@example.com">x</a>' }
        @{ Name = 'plain-http link'; Error = 'published links may use only'
           Body = '<a href="http://example.com/">x</a>'; Fixed = '<a href="https://example.com/">x</a>' }
        @{ Name = 'meta refresh in page content'; Error = 'redirects with'
           Body = '<meta http-equiv="refresh" content="0;URL=''https://example.com/''">'; Fixed = '<a href="https://example.com/">x</a>' }
    )

    $failures = [System.Collections.Generic.List[string]]::new()
    $testRoot = Join-Path ([System.IO.Path]::GetTempPath()) "published-site-$([guid]::NewGuid().ToString('N'))"
    [void](New-Item -ItemType Directory -Path $testRoot)
    try {
        foreach ($case in $cases) {
            foreach ($prefix in '', 'Fixed') {
                $title = $case["${prefix}Title"] ?? 'Home'
                $json = $case["${prefix}Json"] ?? '{"name":"Home"}'
                $body = $case[($prefix ? 'Fixed' : 'Body')] ?? '<p>Text</p>'
                Set-Content -LiteralPath (Join-Path $testRoot 'index.html') -Value ($page.Replace('{0}', $title).Replace('{1}', $json).Replace('{2}', $body))
                Set-Content -LiteralPath (Join-Path $testRoot 'guide.html') -Value ($page.Replace('{0}', 'Guide').Replace('{1}', '{}').Replace('{2}', '<h1 id="top">Guide</h1>'))
                Set-Content -LiteralPath (Join-Path $testRoot 'toc.json') -Value ($case["${prefix}Toc"] ?? $toc)

                # The empty-link correction points at an anchor on the same page, which DocFX checks, not this script.
                $caseErrors = [System.Collections.Generic.List[string]]::new()
                Test-PublishedSite $testRoot $caseErrors 6> $null
                $passed = if ($prefix) { $caseErrors.Count -eq 0 }
                    else { $caseErrors.Count -eq 1 -and $caseErrors[0].Contains($case.Error, [StringComparison]::Ordinal) }
                if (-not $passed) {
                    $fixture = $prefix ? 'corrected' : 'broken'
                    $failures.Add("Self-test '$($case.Name)' ($fixture fixture) reported $($caseErrors.Count) error(s): $($caseErrors -join ' ')")
                }
            }
        }
    }
    finally {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }

    if ($failures.Count -gt 0) {
        $failures | ForEach-Object { Write-Error $_ -ErrorAction Continue }
        exit 1
    }

    Write-Host "Published-site validator self-test passed: $($cases.Count) defects were reported and their corrections passed."
    exit 0
}

if ($SelfTest) {
    Invoke-SelfTest
}

if (-not $SiteDirectory) {
    Write-Error 'Specify -SiteDirectory with the built DocFX site, or -SelfTest.'
    exit 1
}

$siteRoot = if ([System.IO.Path]::IsPathRooted($SiteDirectory)) { $SiteDirectory } else { Join-Path $repoRoot $SiteDirectory }
if (-not (Test-Path -LiteralPath $siteRoot -PathType Container)) {
    Write-Error "The built site was not found: $siteRoot"
    exit 1
}

$errors = [System.Collections.Generic.List[string]]::new()
Test-PublishedSite $siteRoot $errors

if ($errors.Count -gt 0) {
    $errors | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    exit 1
}

Write-Host 'The published site passed the navigation, link, asset, escaping and URL scheme checks.'
