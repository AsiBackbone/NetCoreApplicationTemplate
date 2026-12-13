[CmdletBinding()]
param(
    [string]$ReportPath,

    [string]$UrlListPath,

    [ValidatePattern('^https?://[^/?#]+$')]
    [string]$AllowedOrigin = 'http://localhost:8080',

    [string]$SummaryPath,

    [string]$CanaryUrl,

    [ValidatePattern('^\d+$')]
    [string]$CanaryPluginId = '10024',

    [ValidateSet('None', 'Low', 'Medium', 'High')]
    [string]$FailOnRisk = 'None',

    [string]$SuppressionsPath,

    [switch]$SelfTest
)

# Summarizes an OWASP ZAP traditional-json report for the package-generated NCAT application (#767) and enforces the
# loopback-only scan boundary. The script fails when the report is missing or malformed, or when the report or exported
# URL list contains any URL outside -AllowedOrigin. -UrlListPath is the plain URL list written by the ZAP export job
# (type url). When -CanaryUrl is set, the script also fails unless rule -CanaryPluginId raised an alert on that URL. The
# canary proves the passive scanner actually analyzed traffic, so an empty report cannot be mistaken for a clean
# application.
#
# Alert gate: with -FailOnRisk set to Low, Medium or High, the script fails when any alert at or above that risk has an
# instance that no suppression covers. Alerts below the threshold are always reported and never fail. -SuppressionsPath
# names a JSON file of narrow suppressions. Each one names one rule and one anchored URL pattern, with a rationale, an
# owner and a review condition. Optional parameter, confidence, empty-evidence, and review-by conditions fail closed:
# missing or changed scanner fields do not match, and an expired entry suppresses nothing. With -FailOnRisk None (the
# default) alerts are report-only.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:RiskNames = [ordered]@{
    '3' = 'High'
    '2' = 'Medium'
    '1' = 'Low'
    '0' = 'Informational'
}
$script:ConfidenceNames = [ordered]@{
    '0' = 'False Positive'
    '1' = 'Low'
    '2' = 'Medium'
    '3' = 'High'
    '4' = 'Confirmed'
}

function ConvertTo-MarkdownText {
    param([AllowEmptyString()][string]$Text)

    $escaped = [regex]::Replace(($Text -replace '[\r\n]+', ' '), '([\\`*_{}\[\]()#+\-.!|>])', '\$1')
    return [Net.WebUtility]::HtmlEncode($escaped)
}

function Get-SafeUrlDisplay {
    param([AllowEmptyString()][string]$Url)

    if ([string]::IsNullOrWhiteSpace($Url)) {
        return '(missing URL)'
    }

    $uri = $null
    if ([uri]::TryCreate($Url.Trim(), [UriKind]::Absolute, [ref]$uri)) {
        $authority = if ($uri.IsDefaultPort) { $uri.Host } else { "$($uri.Host):$($uri.Port)" }
        $path = if ($uri.AbsolutePath -ceq '/') { '/' } else { '/<path-redacted>' }
        $query = if ([string]::IsNullOrEmpty($uri.Query)) { '' } else { '?<redacted>' }
        return "$($uri.Scheme)://$authority$path$query"
    }

    return '(invalid URL redacted)'
}

function Get-SafeSuppressionScope {
    param([Parameter(Mandatory = $true)][string]$Pattern)

    $queryStart = $Pattern.IndexOf('\?', [System.StringComparison]::Ordinal)
    if ($queryStart -lt 0) {
        return $Pattern
    }

    return $Pattern.Substring(0, $queryStart) + '$ (query constrained; values omitted)'
}

function Test-InAllowedOrigin {
    param(
        [AllowEmptyString()][string]$Url,
        [Parameter(Mandatory = $true)][string]$Origin
    )

    if ([string]::IsNullOrWhiteSpace($Url)) {
        return $false
    }

    # Scheme and host are case-insensitive, so the origin comparison ignores case consistently. Only the part after
    # the origin (path, query, fragment) may be case-sensitive, and it is never compared here.
    $trimmed = $Url.Trim()
    if ([string]::Equals($trimmed, $Origin, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $true
    }

    foreach ($separator in @('/', '?', '#')) {
        if ($trimmed.StartsWith($Origin + $separator, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Get-PropertyValue {
    param(
        [AllowNull()][object]$InputObject,
        [Parameter(Mandatory = $true)][string]$Name
    )

    if ($null -eq $InputObject) {
        return $null
    }

    $property = $InputObject.PSObject.Properties[$Name]
    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}

function ConvertTo-ZapSuppressionList {
    param(
        [Parameter(Mandatory = $true)][string]$SuppressionsJson,
        [Parameter(Mandatory = $true)][string]$Origin
    )

    # A suppression must start with the literal authorized origin and a literal path character, and must not match
    # arbitrary paths. These probes stand in for "any other URL under the origin".
    $requiredPrefix = '^' + [System.Text.RegularExpressions.Regex]::Escape($Origin) + '/'
    $breadthProbes = @(
        "$Origin/",
        "$Origin/ncat-suppression-breadth-probe",
        "$Origin/ncat-suppression-breadth-probe/nested?probe=1",
        "$Origin/Zz9-breadth-probe"
    )

    try {
        $document = $SuppressionsJson | ConvertFrom-Json -Depth 16
    }
    catch {
        throw "Alert suppressions file is not valid JSON: $($_.Exception.Message)"
    }

    $entries = Get-PropertyValue -InputObject $document -Name 'suppressions'
    if ($null -eq $document -or $null -eq $document.PSObject.Properties['suppressions']) {
        throw "Alert suppressions file must contain a 'suppressions' array."
    }

    $list = [System.Collections.Generic.List[object]]::new()
    $index = 0
    foreach ($entry in @($entries)) {
        $label = "Suppression #$index"
        if ($null -eq $entry -or $entry -isnot [System.Management.Automation.PSCustomObject]) {
            throw "$label must be an object with pluginId, urlPattern, rationale, owner, and reviewCondition."
        }

        $requiredFields = @('pluginId', 'urlPattern', 'rationale', 'owner', 'reviewCondition')
        $optionalFields = @('parameter', 'confidence', 'evidenceCondition', 'reviewBy')
        foreach ($property in $entry.PSObject.Properties) {
            if (@($requiredFields + $optionalFields) -cnotcontains $property.Name) {
                throw "$label has unknown field '$($property.Name)'."
            }
        }

        $values = @{}
        foreach ($field in $requiredFields) {
            $property = $entry.PSObject.Properties[$field]
            if ($null -eq $property -or $property.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($property.Value)) {
                throw "$label field '$field' must be a non-empty JSON string."
            }

            $values[$field] = $property.Value.Trim()
        }

        foreach ($field in $optionalFields) {
            $property = $entry.PSObject.Properties[$field]
            if ($null -ne $property) {
                if ($property.Value -isnot [string] -or [string]::IsNullOrWhiteSpace($property.Value)) {
                    throw "$label optional field '$field' must be a non-empty JSON string when present."
                }

                $values[$field] = $property.Value.Trim()
            }
        }

        if ($values.pluginId -notmatch '^\d+$') {
            throw "$label has non-numeric pluginId '$($values.pluginId)'."
        }

        if ($values.ContainsKey('confidence') -and $script:ConfidenceNames.Values -cnotcontains $values.confidence) {
            throw "$label confidence must be one of $($script:ConfidenceNames.Values -join ', '): '$($values.confidence)'."
        }

        if ($values.ContainsKey('evidenceCondition') -and $values.evidenceCondition -cne 'empty') {
            throw "$label evidenceCondition must be 'empty'; evidence content is never copied into suppression files."
        }

        $reviewBy = $null
        if ($values.ContainsKey('reviewBy')) {
            $parsedReviewBy = [datetime]::MinValue
            if ($values.reviewBy -notmatch '^\d{4}-\d{2}-\d{2}$' -or
                -not [datetime]::TryParseExact($values.reviewBy, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsedReviewBy)) {
                throw "$label reviewBy must be a calendar date in the form yyyy-MM-dd: '$($values.reviewBy)'."
            }

            $reviewBy = $parsedReviewBy.Date
        }

        # Narrow by construction: anchored at both ends, rooted at the literal authorized origin, and naming exactly one
        # literal URL path. Only the query string, after an escaped \?, may use regular-expression syntax.
        $pattern = $values.urlPattern
        if (-not $pattern.StartsWith('^') -or -not $pattern.EndsWith('$') -or $pattern.EndsWith('\$')) {
            throw "$label urlPattern must be anchored with ^ and `$: '$pattern'."
        }

        if (-not $pattern.StartsWith($requiredPrefix, [System.StringComparison]::Ordinal) -or
            $pattern.Length -le $requiredPrefix.Length -or
            $pattern[$requiredPrefix.Length] -notmatch '[A-Za-z0-9_~-]') {
            throw "$label urlPattern must start with the literal origin '$requiredPrefix' followed by a literal path character: '$pattern'."
        }

        $body = $pattern.Substring($requiredPrefix.Length, $pattern.Length - $requiredPrefix.Length - 1)
        $queryStart = $body.IndexOf('\?', [System.StringComparison]::Ordinal)
        $pathPart = if ($queryStart -ge 0) { $body.Substring(0, $queryStart) } else { $body }
        if ($pathPart -notmatch '^(?:[A-Za-z0-9_~%/-]|\\[.\-])+$') {
            throw "$label urlPattern must name one literal URL path: only letters, digits, '/', '_', '~', '%', '-', and escaped '\.' or '\-' are allowed before an optional '\?' query part: '$pattern'."
        }

        # Alternation would let a second branch escape the literal path, so an unescaped | is never allowed.
        if ($pattern -match '(?<!\\)(?:\\\\)*\|') {
            throw "$label urlPattern must not use alternation (|): '$pattern'."
        }

        try {
            $regex = [System.Text.RegularExpressions.Regex]::new(
                $pattern,
                [System.Text.RegularExpressions.RegexOptions]::CultureInvariant,
                [TimeSpan]::FromSeconds(1))
        }
        catch {
            throw "$label urlPattern is not a valid regular expression: $($_.Exception.Message)"
        }

        foreach ($probe in $breadthProbes) {
            if ($regex.IsMatch($probe)) {
                throw "$label urlPattern is too broad: it matches '$probe'. Name a specific URL path: '$pattern'."
            }
        }

        $list.Add([pscustomobject]@{
                Index           = $index
                PluginId        = $values.pluginId
                UrlPattern      = $pattern
                Regex           = $regex
                Rationale       = $values.rationale
                Owner           = $values.owner
                ReviewCondition = $values.reviewCondition
                Parameter       = if ($values.ContainsKey('parameter')) { $values.parameter } else { $null }
                Confidence      = if ($values.ContainsKey('confidence')) { $values.confidence } else { $null }
                EvidenceCondition = if ($values.ContainsKey('evidenceCondition')) { $values.evidenceCondition } else { $null }
                ReviewBy        = $reviewBy
            })
        $index++
    }

    return , $list.ToArray()
}

function Get-ZapDastResult {
    param(
        [Parameter(Mandatory = $true)][string]$ReportJson,
        [AllowEmptyCollection()][string[]]$UrlList = @(),
        [Parameter(Mandatory = $true)][string]$Origin,
        [string]$CanaryUrl,
        [string]$CanaryPluginId = '10024',
        [ValidateSet('None', 'Low', 'Medium', 'High')][string]$FailOnRisk = 'None',
        [AllowEmptyCollection()][object[]]$Suppressions = @()
    )

    $canaryDetected = $false
    $failOnRiskCode = switch ($FailOnRisk) {
        'Low' { 1 }
        'Medium' { 2 }
        'High' { 3 }
        default { [int]::MaxValue }
    }

    $today = [datetime]::UtcNow.Date
    $expiredSuppressions = @($Suppressions | Where-Object { $null -ne $_.ReviewBy -and $_.ReviewBy -lt $today })
    $inForceSuppressions = @($Suppressions | Where-Object { $null -eq $_.ReviewBy -or $_.ReviewBy -ge $today })
    $suppressionMatches = @{}
    foreach ($suppression in $inForceSuppressions) {
        $suppressionMatches[$suppression.Index] = 0
    }

    $gateViolations = [System.Collections.Generic.List[object]]::new()

    try {
        $report = $ReportJson | ConvertFrom-Json -Depth 64
    }
    catch {
        throw "ZAP report is not valid JSON: $($_.Exception.Message)"
    }

    $sites = Get-PropertyValue -InputObject $report -Name 'site'
    if ($null -eq $sites) {
        throw 'ZAP report does not contain a site list.'
    }

    $scopeViolations = [System.Collections.Generic.SortedSet[string]]::new([System.StringComparer]::Ordinal)
    $alerts = [System.Collections.Generic.List[object]]::new()
    $counts = [ordered]@{}
    foreach ($riskName in $script:RiskNames.Values) {
        $counts[$riskName] = [pscustomobject]@{ Detected = 0; Suppressed = 0; Unsuppressed = 0 }
    }

    foreach ($site in @($sites)) {
        $siteName = [string](Get-PropertyValue -InputObject $site -Name '@name')
        if (-not (Test-InAllowedOrigin -Url $siteName -Origin $Origin)) {
            [void]$scopeViolations.Add("report site: $(Get-SafeUrlDisplay -Url $siteName)")
        }

        foreach ($alert in @(Get-PropertyValue -InputObject $site -Name 'alerts')) {
            if ($null -eq $alert) {
                continue
            }

            $riskCode = [string](Get-PropertyValue -InputObject $alert -Name 'riskcode')
            $riskName = $script:RiskNames[$riskCode]
            if ($null -eq $riskName) {
                throw "ZAP alert '$(Get-PropertyValue -InputObject $alert -Name 'name')' has unknown riskcode '$riskCode'."
            }

            $pluginId = [string](Get-PropertyValue -InputObject $alert -Name 'pluginid')
            $alertName = [string](Get-PropertyValue -InputObject $alert -Name 'name')
            $instances = @(@(Get-PropertyValue -InputObject $alert -Name 'instances') | Where-Object { $null -ne $_ })
            $suppressedCount = 0
            $scannerCheckCount = 0
            foreach ($instance in $instances) {
                $uri = [string](Get-PropertyValue -InputObject $instance -Name 'uri')
                if (-not (Test-InAllowedOrigin -Url $uri -Origin $Origin)) {
                    [void]$scopeViolations.Add("alert instance: $(Get-SafeUrlDisplay -Url $uri)")
                }

                if (-not [string]::IsNullOrWhiteSpace($CanaryUrl) -and
                    $pluginId -eq $CanaryPluginId -and
                    [string]::Equals($uri.Trim(), $CanaryUrl.Trim(), [System.StringComparison]::OrdinalIgnoreCase)) {
                    $canaryDetected = $true
                    $scannerCheckCount++
                    # The designated scanner-check instance remains in all severity totals, but can never be suppressed.
                    continue
                }

                foreach ($suppression in $inForceSuppressions) {
                    if ($suppression.PluginId -ne $pluginId -or -not $suppression.Regex.IsMatch($uri.Trim())) {
                        continue
                    }

                    if ($null -ne $suppression.Parameter) {
                        $parameter = $instance.PSObject.Properties['param']
                        if ($null -eq $parameter -or $parameter.Value -isnot [string] -or [string]$parameter.Value -cne $suppression.Parameter) {
                            continue
                        }
                    }

                    if ($null -ne $suppression.Confidence) {
                        $confidence = $alert.PSObject.Properties['confidence']
                        $confidenceName = if ($null -eq $confidence) { $null } else { $script:ConfidenceNames[[string]$confidence.Value] }
                        if ($null -eq $confidenceName -or $confidenceName -cne $suppression.Confidence) {
                            continue
                        }
                    }

                    if ($suppression.EvidenceCondition -ceq 'empty') {
                        $evidence = $instance.PSObject.Properties['evidence']
                        if ($null -eq $evidence -or $evidence.Value -isnot [string] -or -not [string]::IsNullOrEmpty([string]$evidence.Value)) {
                            continue
                        }
                    }

                    $suppressionMatches[$suppression.Index]++
                    $suppressedCount++
                    break
                }
            }

            $countValue = Get-PropertyValue -InputObject $alert -Name 'count'
            $instanceCount = if ($null -ne $countValue -and "$countValue" -match '^\d+$') { [int]$countValue } else { $instances.Count }

            # Only listed instances can be shown to be suppressed. Any instance the count reports but the report does not
            # list (or an alert with no listed instances at all) is treated as unsuppressed.
            $totalInstances = [Math]::Max([Math]::Max($instanceCount, $instances.Count), 1)
            $unsuppressedCount = $totalInstances - $suppressedCount

            if ([int]$riskCode -ge $failOnRiskCode -and $unsuppressedCount -gt 0) {
                $gateViolations.Add([pscustomobject]@{
                        Risk         = $riskName
                        PluginId     = $pluginId
                        Name         = $alertName
                        Unsuppressed = $unsuppressedCount
                    })
            }

            $counts[$riskName].Detected += $totalInstances
            $counts[$riskName].Suppressed += $suppressedCount
            $counts[$riskName].Unsuppressed += $unsuppressedCount
            $alerts.Add([pscustomobject]@{
                    RiskCode   = [int]$riskCode
                    Risk       = $riskName
                    PluginId   = $pluginId
                    Name       = $alertName
                    Instances  = $totalInstances
                    Suppressed = $suppressedCount
                    Unsuppressed = $unsuppressedCount
                    ScannerChecks = $scannerCheckCount
                })
        }
    }

    foreach ($line in $UrlList) {
        if ([string]::IsNullOrWhiteSpace($line)) {
            continue
        }

        if (-not (Test-InAllowedOrigin -Url $line -Origin $Origin)) {
            [void]$scopeViolations.Add("requested URL: $(Get-SafeUrlDisplay -Url $line.Trim())")
        }
    }

    $sortedAlerts = @($alerts | Sort-Object -Property @{ Expression = 'RiskCode'; Descending = $true }, PluginId, Name)

    $gateViolationCount = 0
    foreach ($violation in $gateViolations) {
        $gateViolationCount += $violation.Unsuppressed
    }
    $canaryPassed = [string]::IsNullOrWhiteSpace($CanaryUrl) -or $canaryDetected
    return [pscustomobject]@{
        ZapVersion        = [string](Get-PropertyValue -InputObject $report -Name '@version')
        Counts            = $counts
        Alerts            = $sortedAlerts
        RequestedUrlCount = @($UrlList | Where-Object { -not [string]::IsNullOrWhiteSpace($_) }).Count
        ScopeViolations   = @($scopeViolations)
        CanaryUrl         = $CanaryUrl
        CanaryPluginId    = $CanaryPluginId
        CanaryDetected    = $canaryDetected
        FailOnRisk        = $FailOnRisk
        GateViolations    = @($gateViolations)
        UnsuppressedAtThreshold = [int]$gateViolationCount
        Passed            = $scopeViolations.Count -eq 0 -and $canaryPassed -and $gateViolations.Count -eq 0
        SuppressionCount  = @($Suppressions).Count
        AppliedSuppressions = @($inForceSuppressions | Where-Object { $suppressionMatches[$_.Index] -gt 0 } | ForEach-Object {
                [pscustomobject]@{ Suppression = $_; Matched = $suppressionMatches[$_.Index] }
            })
        UnusedSuppressions = @($inForceSuppressions | Where-Object { $suppressionMatches[$_.Index] -eq 0 })
        ExpiredSuppressions = $expiredSuppressions
    }
}

function ConvertTo-ZapDastMarkdown {
    param(
        [Parameter(Mandatory = $true)][object]$Result,
        [Parameter(Mandatory = $true)][string]$Origin
    )

    $enforcing = $Result.FailOnRisk -ne 'None'
    $builder = [System.Text.StringBuilder]::new()
    [void]$builder.AppendLine('### OWASP ZAP DAST gate')
    [void]$builder.AppendLine()
    [void]$builder.AppendLine("- Target: ``$(ConvertTo-MarkdownText -Text $Origin)`` (package-generated application, loopback only)")
    [void]$builder.AppendLine("- Overall gate verdict: **$(if ($Result.Passed) { 'PASSED' } else { 'FAILED' })**")
    [void]$builder.AppendLine("- Configured threshold: **$($Result.FailOnRisk)**")
    [void]$builder.AppendLine("- Unsuppressed instances at or above threshold: **$($Result.UnsuppressedAtThreshold)**")
    if (-not [string]::IsNullOrWhiteSpace($Result.ZapVersion)) {
        [void]$builder.AppendLine("- ZAP version: $(ConvertTo-MarkdownText -Text $Result.ZapVersion)")
    }
    [void]$builder.AppendLine("- Requested URLs: $($Result.RequestedUrlCount)")
    [void]$builder.AppendLine($(if ($Result.ScopeViolations.Count -eq 0) {
                '- Scope guard: **PASSED** (no URL outside the authorized origin)'
            } else {
                "- Scope guard: **FAILED** ($($Result.ScopeViolations.Count) out-of-scope URL(s))"
            }))
    if (-not [string]::IsNullOrWhiteSpace($Result.CanaryUrl)) {
        [void]$builder.AppendLine($(if ($Result.CanaryDetected) {
                    "- Scanner check: **DETECTED** (rule $($Result.CanaryPluginId) on the designated canary)"
                } else {
                    "- Scanner check: **MISSING** (rule $($Result.CanaryPluginId) did not fire on the designated canary)"
                }))
    }
    if (-not $enforcing) {
        [void]$builder.AppendLine('- Alert threshold gate: report-only')
    }

    [void]$builder.AppendLine()
    [void]$builder.AppendLine('| Risk | Detected | Suppressed | Unsuppressed |')
    [void]$builder.AppendLine('|:---|---:|---:|---:|')
    foreach ($entry in $Result.Counts.GetEnumerator()) {
        [void]$builder.AppendLine("| $($entry.Key) | $($entry.Value.Detected) | $($entry.Value.Suppressed) | $($entry.Value.Unsuppressed) |")
    }

    if ($Result.Alerts.Count -gt 0) {
        [void]$builder.AppendLine()
        [void]$builder.AppendLine('| Risk | Rule | Alert | Instances | Suppressed | Unsuppressed | Scanner check |')
        [void]$builder.AppendLine('|:---|:---|:---|---:|---:|---:|---:|')
        foreach ($alert in $Result.Alerts) {
            $name = ConvertTo-MarkdownText -Text $alert.Name
            [void]$builder.AppendLine("| $($alert.Risk) | $($alert.PluginId) | $name | $($alert.Instances) | $($alert.Suppressed) | $($alert.Unsuppressed) | $($alert.ScannerChecks) |")
        }
    }

    if ($Result.AppliedSuppressions.Count -gt 0) {
        [void]$builder.AppendLine()
        [void]$builder.AppendLine('Applied reviewed suppressions:')
        foreach ($applied in $Result.AppliedSuppressions) {
            $suppression = $applied.Suppression
            $scope = ConvertTo-MarkdownText -Text (Get-SafeSuppressionScope -Pattern $suppression.UrlPattern)
            $conditions = @()
            if ($null -ne $suppression.Parameter) { $conditions += "parameter must remain $(ConvertTo-MarkdownText -Text $suppression.Parameter)" }
            if ($null -ne $suppression.Confidence) { $conditions += "confidence must remain $(ConvertTo-MarkdownText -Text $suppression.Confidence)" }
            if ($suppression.EvidenceCondition -ceq 'empty') { $conditions += 'evidence must remain present and empty' }
            $review = if ($null -ne $suppression.ReviewBy) { "; review by $($suppression.ReviewBy.ToString('yyyy-MM-dd'))" } else { '' }
            [void]$builder.AppendLine("- Rule $($suppression.PluginId), ``$scope``: $($applied.Matched) instance(s) suppressed. Rationale: $(ConvertTo-MarkdownText -Text $suppression.Rationale). Owner: $(ConvertTo-MarkdownText -Text $suppression.Owner)$review. Review trigger: $(ConvertTo-MarkdownText -Text $suppression.ReviewCondition). Conditions: $($conditions -join '; ').")
        }
    }

    if ($Result.GateViolations.Count -gt 0) {
        [void]$builder.AppendLine()
        [void]$builder.AppendLine('Alerts failing the gate:')
        foreach ($violation in $Result.GateViolations) {
            [void]$builder.AppendLine("- $($violation.Risk) rule $($violation.PluginId) ($(ConvertTo-MarkdownText -Text $violation.Name)): $($violation.Unsuppressed) unsuppressed instance(s)")
        }
    }

    foreach ($suppression in $Result.ExpiredSuppressions) {
        $scope = ConvertTo-MarkdownText -Text (Get-SafeSuppressionScope -Pattern $suppression.UrlPattern)
        [void]$builder.AppendLine("- Expired suppression (rule $($suppression.PluginId), ``$scope``, review by $($suppression.ReviewBy.ToString('yyyy-MM-dd'))) suppresses nothing and should be reviewed or removed.")
    }
    foreach ($suppression in $Result.UnusedSuppressions) {
        $scope = ConvertTo-MarkdownText -Text (Get-SafeSuppressionScope -Pattern $suppression.UrlPattern)
        [void]$builder.AppendLine("- Unused suppression (rule $($suppression.PluginId), ``$scope``, owner: $(ConvertTo-MarkdownText -Text $suppression.Owner)) matched no instances.")
    }

    if ($Result.ScopeViolations.Count -gt 0) {
        [void]$builder.AppendLine()
        [void]$builder.AppendLine('Scope violations (sensitive URL components redacted):')
        foreach ($violation in $Result.ScopeViolations) {
            [void]$builder.AppendLine("- $(ConvertTo-MarkdownText -Text $violation)")
        }
    }

    return $builder.ToString()
}

function Invoke-SelfTest {
    $origin = 'http://localhost:8080'
    $failures = [System.Collections.Generic.List[string]]::new()

    function Assert-True {
        param([bool]$Condition, [string]$Message)
        if (-not $Condition) {
            $failures.Add($Message)
        }
    }

    Assert-True (Test-InAllowedOrigin -Url 'http://localhost:8080' -Origin $origin) 'Bare origin must be in scope.'
    Assert-True (Test-InAllowedOrigin -Url 'http://localhost:8080/health/live' -Origin $origin) 'Origin path must be in scope.'
    Assert-True (Test-InAllowedOrigin -Url 'http://localhost:8080?x=1' -Origin $origin) 'Origin query must be in scope.'
    Assert-True (-not (Test-InAllowedOrigin -Url 'http://localhost:80801/' -Origin $origin)) 'Port prefix must be out of scope.'
    Assert-True (-not (Test-InAllowedOrigin -Url 'http://localhost:8080.example.com/' -Origin $origin)) 'Host prefix must be out of scope.'
    Assert-True (-not (Test-InAllowedOrigin -Url 'https://localhost:8080/' -Origin $origin)) 'Scheme change must be out of scope.'
    Assert-True (-not (Test-InAllowedOrigin -Url 'https://login.example.com/authorize' -Origin $origin)) 'External host must be out of scope.'
    Assert-True (-not (Test-InAllowedOrigin -Url '' -Origin $origin)) 'Empty URL must be out of scope.'
    Assert-True (Test-InAllowedOrigin -Url 'HTTP://LOCALHOST:8080' -Origin $origin) 'Bare origin must match regardless of case.'
    Assert-True (Test-InAllowedOrigin -Url 'HTTP://LocalHost:8080/Account/Login' -Origin $origin) 'Origin path must match regardless of origin case.'
    Assert-True (-not (Test-InAllowedOrigin -Url 'HTTP://LOCALHOST:80801' -Origin $origin)) 'Case-insensitive matching must not admit a port prefix.'

    $cleanReport = @'
{
  "@programName": "ZAP",
  "@version": "2.17.0",
  "site": [
    {
      "@name": "http://localhost:8080",
      "alerts": [
        { "pluginid": "10049", "name": "Storable and Cacheable Content", "riskcode": "0", "count": "2",
          "instances": [ { "uri": "http://localhost:8080/" }, { "uri": "http://localhost:8080/health/live" } ] },
        { "pluginid": "10038", "name": "Content Security Policy | Test", "riskcode": "2", "count": "1",
          "instances": [ { "uri": "http://localhost:8080/Account/Login" } ] }
      ]
    }
  ]
}
'@
    $clean = Get-ZapDastResult -ReportJson $cleanReport -UrlList @('http://localhost:8080/', 'http://localhost:8080/robots.txt', '') -Origin $origin
    Assert-True ($clean.ScopeViolations.Count -eq 0) 'Clean report must have no scope violations.'
    Assert-True ($clean.Counts['Medium'].Detected -eq 1) 'Clean report must count one Medium instance.'
    Assert-True ($clean.Counts['Informational'].Detected -eq 2) 'Clean report must count two Informational instances.'
    Assert-True ($clean.Counts['High'].Detected -eq 0) 'Clean report must count zero High instances.'
    Assert-True ($clean.Alerts[0].Risk -eq 'Medium') 'Alerts must be ordered by descending risk.'
    Assert-True ($clean.RequestedUrlCount -eq 2) 'Blank URL-list lines must be ignored.'
    $markdown = ConvertTo-ZapDastMarkdown -Result $clean -Origin $origin
    Assert-True ($markdown.Contains('Scope guard: **PASSED**')) 'Clean summary must report the scope guard as passed.'
    Assert-True ($markdown.Contains('Content Security Policy \| Test')) 'Summary must escape table pipes in alert names.'

    $leakyReport = @'
{
  "site": [
    { "@name": "http://localhost:8080", "alerts": [
        { "pluginid": "1", "name": "x", "riskcode": "1", "instances": [ { "uri": "https://idp.example.com/cb" } ] } ] },
    { "@name": "https://idp.example.com", "alerts": [] }
  ]
}
'@
    $leaky = Get-ZapDastResult -ReportJson $leakyReport -UrlList @('https://cdn.example.net/x.js') -Origin $origin
    Assert-True ($leaky.ScopeViolations.Count -eq 3) "Leaky report must report 3 scope violations, found $($leaky.ScopeViolations.Count)."
    Assert-True ((ConvertTo-ZapDastMarkdown -Result $leaky -Origin $origin).Contains('Scope guard: **FAILED**')) 'Leaky summary must report failure.'

    foreach ($invalid in @('not json', '{ "@version": "2.17.0" }', '{ "site": [ { "@name": "http://localhost:8080", "alerts": [ { "riskcode": "9" } ] } ] }')) {
        $threw = $false
        try {
            [void](Get-ZapDastResult -ReportJson $invalid -Origin $origin)
        }
        catch {
            $threw = $true
        }

        Assert-True $threw "Malformed report must throw: $invalid"
    }

    $empty = Get-ZapDastResult -ReportJson '{ "site": [ { "@name": "http://localhost:8080", "alerts": [] } ] }' -Origin $origin
    Assert-True ($empty.Alerts.Count -eq 0) 'Report without alerts must produce no alert rows.'

    $canaryUrl = 'http://localhost:8080/Account/Login?password=zap-passive-canary'
    $canaryReport = @'
{
  "site": [ { "@name": "http://localhost:8080", "alerts": [
    { "pluginid": "10024", "name": "Information Disclosure - Sensitive Information in URL", "riskcode": "0",
      "instances": [ { "uri": "http://localhost:8080/Account/Login?password=zap-passive-canary" } ] } ] } ]
}
'@
    $withCanary = Get-ZapDastResult -ReportJson $canaryReport -Origin $origin -CanaryUrl $canaryUrl
    Assert-True $withCanary.CanaryDetected 'Canary alert on the canary URL must be detected.'
    Assert-True ((ConvertTo-ZapDastMarkdown -Result $withCanary -Origin $origin).Contains('Scanner check: **DETECTED**')) 'Summary must report a detected scanner check.'

    $silent = Get-ZapDastResult -ReportJson '{ "site": [ { "@name": "http://localhost:8080", "alerts": [] } ] }' -Origin $origin -CanaryUrl $canaryUrl
    Assert-True (-not $silent.CanaryDetected) 'An empty report must not satisfy the canary.'
    Assert-True ((ConvertTo-ZapDastMarkdown -Result $silent -Origin $origin).Contains('Scanner check: **MISSING**')) 'Summary must report a missing scanner check.'

    $wrongRule = Get-ZapDastResult -ReportJson ($canaryReport -replace '"10024"', '"10049"') -Origin $origin -CanaryUrl $canaryUrl
    Assert-True (-not $wrongRule.CanaryDetected) 'A different rule on the canary URL must not satisfy the canary.'

    $wrongUrl = Get-ZapDastResult -ReportJson ($canaryReport -replace 'zap-passive-canary', 'other') -Origin $origin -CanaryUrl $canaryUrl
    Assert-True (-not $wrongUrl.CanaryDetected) 'The canary rule on another URL must not satisfy the canary.'

    Assert-True (-not ((ConvertTo-ZapDastMarkdown -Result $empty -Origin $origin).Contains('Scanner check:'))) 'Summary must omit the scanner-check line when no canary is configured.'

    # Alert gate. Mirrors the insecure-headers regression fixture: Medium CSP and anti-clickjacking alerts.
    $gateReport = @'
{
  "site": [ { "@name": "http://localhost:8080", "alerts": [
    { "pluginid": "10038", "name": "Content Security Policy (CSP) Header Not Set", "riskcode": "2", "count": "2",
      "instances": [ { "uri": "http://localhost:8080/Account/Login" }, { "uri": "http://localhost:8080/robots.txt" } ] },
    { "pluginid": "10021", "name": "X-Content-Type-Options Header Missing", "riskcode": "1", "count": "1",
      "instances": [ { "uri": "http://localhost:8080/css/landing.css" } ] },
    { "pluginid": "10024", "name": "Information Disclosure - Sensitive Information in URL", "riskcode": "0", "count": "1",
      "instances": [ { "uri": "http://localhost:8080/Account/Login?password=zap-passive-canary" } ] } ] } ]
}
'@
    $reportOnly = Get-ZapDastResult -ReportJson $gateReport -Origin $origin
    Assert-True ($reportOnly.GateViolations.Count -eq 0) 'FailOnRisk None must never produce gate violations.'
    Assert-True ((ConvertTo-ZapDastMarkdown -Result $reportOnly -Origin $origin).Contains('Alert threshold gate: report-only')) 'Report-only summary must say the gate is report-only.'

    $mediumGate = Get-ZapDastResult -ReportJson $gateReport -Origin $origin -FailOnRisk Medium
    Assert-True ($mediumGate.GateViolations.Count -eq 1) "An unsuppressed Medium alert must fail a Medium gate (found $($mediumGate.GateViolations.Count))."
    Assert-True ($mediumGate.GateViolations[0].PluginId -eq '10038' -and $mediumGate.GateViolations[0].Unsuppressed -eq 2) 'The Medium gate must report both unsuppressed CSP instances.'
    $mediumMarkdown = ConvertTo-ZapDastMarkdown -Result $mediumGate -Origin $origin
    Assert-True ($mediumMarkdown.Contains('Overall gate verdict: **FAILED**') -and $mediumMarkdown.Contains('Alerts failing the gate:')) 'A failing gate must be visible in the summary.'

    $highGate = Get-ZapDastResult -ReportJson $gateReport -Origin $origin -FailOnRisk High
    Assert-True ($highGate.GateViolations.Count -eq 0) 'A Medium alert must not fail a High gate.'

    $highReport = $gateReport -replace '"pluginid": "10038", "name": "Content Security Policy \(CSP\) Header Not Set", "riskcode": "2"', '"pluginid": "40012", "name": "Cross Site Scripting (Reflected)", "riskcode": "3"'
    Assert-True ($highReport -ne $gateReport) 'The High fixture must replace the Medium alert.'
    $highOnHigh = Get-ZapDastResult -ReportJson $highReport -Origin $origin -FailOnRisk High
    Assert-True ($highOnHigh.GateViolations.Count -eq 1 -and $highOnHigh.GateViolations[0].Risk -eq 'High' -and $highOnHigh.GateViolations[0].Unsuppressed -eq 2) 'An unsuppressed High alert must fail a High gate.'
    $highOnMedium = Get-ZapDastResult -ReportJson $highReport -Origin $origin -FailOnRisk Medium
    Assert-True ($highOnMedium.GateViolations.Count -eq 1 -and $highOnMedium.GateViolations[0].PluginId -eq '40012') 'An unsuppressed High alert must fail the Medium gate used in CI.'
    $lowGate = Get-ZapDastResult -ReportJson $gateReport -Origin $origin -FailOnRisk Low
    Assert-True ($lowGate.GateViolations.Count -eq 2) 'A Low gate must also catch the Low alert but never Informational ones.'

    $narrow = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson @'
{ "suppressions": [
  { "pluginId": "10038", "urlPattern": "^http://localhost:8080/robots\\.txt$", "rationale": "Plain-text file; CSP does not apply.",
    "owner": "maintainers", "reviewCondition": "Revisit if robots.txt becomes HTML." },
  { "pluginId": "10098", "urlPattern": "^http://localhost:8080/unused$", "rationale": "Unused example.",
    "owner": "maintainers", "reviewCondition": "Remove when unused." } ] }
'@
    $partial = Get-ZapDastResult -ReportJson $gateReport -Origin $origin -FailOnRisk Medium -Suppressions $narrow
    Assert-True ($partial.GateViolations.Count -eq 1 -and $partial.GateViolations[0].Unsuppressed -eq 1) 'A suppression covering one instance must leave the other instance failing the gate.'
    Assert-True (@($partial.UnusedSuppressions).Count -eq 1 -and $partial.UnusedSuppressions[0].PluginId -eq '10098') 'Suppressions that match nothing must be reported as unused.'
    Assert-True ((ConvertTo-ZapDastMarkdown -Result $partial -Origin $origin).Contains('| Medium | 10038 | Content Security Policy \(CSP\) Header Not Set | 2 | 1 | 1 |')) 'The summary must show suppressed and unsuppressed instance counts.'

    $both = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson @'
{ "suppressions": [
  { "pluginId": "10038", "urlPattern": "^http://localhost:8080/robots\\.txt$", "rationale": "Fixture only.",
    "owner": "maintainers", "reviewCondition": "Self-test fixture." },
  { "pluginId": "10038", "urlPattern": "^http://localhost:8080/Account/Login$", "rationale": "Fixture only.",
    "owner": "maintainers", "reviewCondition": "Self-test fixture." } ] }
'@
    $covered = Get-ZapDastResult -ReportJson $gateReport -Origin $origin -FailOnRisk Medium -Suppressions $both
    Assert-True ($covered.GateViolations.Count -eq 0) 'An alert whose every instance is suppressed must pass the gate.'

    $wrongPlugin = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson '{ "suppressions": [ { "pluginId": "10020", "urlPattern": "^http://localhost:8080/Account/Login$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }'
    $otherRule = Get-ZapDastResult -ReportJson $gateReport -Origin $origin -FailOnRisk Medium -Suppressions $wrongPlugin
    Assert-True ($otherRule.GateViolations.Count -eq 1) 'A suppression for a different rule must not suppress the alert.'

    $noInstances = Get-ZapDastResult -ReportJson '{ "site": [ { "@name": "http://localhost:8080", "alerts": [ { "pluginid": "40012", "name": "x", "riskcode": "3", "count": "1" } ] } ] }' -Origin $origin -FailOnRisk Medium -Suppressions $both
    Assert-True ($noInstances.GateViolations.Count -eq 1) 'An alert without listed instances must not be treated as suppressed.'

    $truncated = Get-ZapDastResult -ReportJson ($gateReport -replace '"riskcode": "2", "count": "2"', '"riskcode": "2", "count": "3"') -Origin $origin -FailOnRisk Medium -Suppressions $both
    Assert-True ($truncated.GateViolations.Count -eq 1 -and $truncated.GateViolations[0].Unsuppressed -eq 1) 'Instances counted but not listed must be treated as unsuppressed even when every listed instance is suppressed.'

    $queryScoped = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/Account/Login\\?ReturnUrl=.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }'
    Assert-True (@($queryScoped).Count -eq 1) 'A literal path with a regular-expression query part must be accepted.'
    Assert-True ($queryScoped[0].Regex.IsMatch('http://localhost:8080/Account/Login?ReturnUrl=%2Frobots.txt')) 'A query-scoped suppression must match its path with any query value.'
    Assert-True (-not $queryScoped[0].Regex.IsMatch('http://localhost:8080/Account/LoginX?ReturnUrl=1')) 'A query-scoped suppression must not match a different path.'

    # Issue #800 worked example: rule 6 is High but suppressible only when the actual traditional-json fields retain
    # confidence code 1 (Low), the reviewed ReturnUrl parameter, and a present empty evidence string.
    $conditional = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson @'
{ "suppressions": [ {
  "pluginId": "6", "urlPattern": "^http://localhost:8080/Account/Login\\?ReturnUrl=.*$", "parameter": "ReturnUrl",
  "confidence": "Low", "evidenceCondition": "empty", "rationale": "ReturnUrl is a validated redirect target with no file-system use.",
  "owner": "NCAT maintainers", "reviewBy": "2099-01-01", "reviewCondition": "Revisit if login redirect handling or file-backed use changes." } ] }
'@
    $exampleReport = @'
{ "site": [ { "@name": "http://localhost:8080", "alerts": [
  { "pluginid": "6", "name": "Path Traversal", "riskcode": "3", "confidence": "1", "count": "1",
    "instances": [ { "uri": "http://localhost:8080/Account/Login?ReturnUrl=%2FLogin", "param": "ReturnUrl", "evidence": "" } ] },
  { "pluginid": "10049", "name": "Storable and Cacheable Content", "riskcode": "0", "count": "3",
    "instances": [ { "uri": "http://localhost:8080/" }, { "uri": "http://localhost:8080/health/live" }, { "uri": "http://localhost:8080/health/ready" } ] },
  { "pluginid": "10024", "name": "Information Disclosure - Sensitive Information in URL", "riskcode": "0", "count": "1",
    "instances": [ { "uri": "http://localhost:8080/Account/Login?password=zap-passive-canary" } ] }
] } ] }
'@
    $example = Get-ZapDastResult -ReportJson $exampleReport -Origin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium -Suppressions $conditional
    $exampleMarkdown = ConvertTo-ZapDastMarkdown -Result $example -Origin $origin
    Assert-True $example.Passed 'The worked example must pass when the only High instance satisfies every reviewed condition.'
    Assert-True ($example.Counts.High.Detected -eq 1 -and $example.Counts.High.Suppressed -eq 1 -and $example.Counts.High.Unsuppressed -eq 0) 'The worked example must show High 1/1/0.'
    Assert-True ($example.Counts.Informational.Detected -eq 4 -and $example.Counts.Informational.Suppressed -eq 0 -and $example.Counts.Informational.Unsuppressed -eq 4) 'The worked example must show Informational 4/0/4, including the scanner check.'
    Assert-True ($exampleMarkdown.Contains('Applied reviewed suppressions:') -and $exampleMarkdown.Contains('1 instance(s) suppressed')) 'The summary must explain an applied suppression and its matched count.'
    Assert-True (-not $exampleMarkdown.Contains('%2FLogin') -and -not $exampleMarkdown.Contains('ReturnUrl=.*')) 'The summary must omit query values and query match expressions.'

    foreach ($changed in @(
            @{ Search = '"param": "ReturnUrl"'; Replace = '"param": "Other"'; Message = 'an unrelated parameter on the same path' },
            @{ Search = '"param": "ReturnUrl"'; Replace = '"other": "ReturnUrl"'; Message = 'a missing parameter field' },
            @{ Search = '"evidence": ""'; Replace = '"evidence": "new scanner evidence"'; Message = 'new evidence' },
            @{ Search = '"confidence": "1"'; Replace = '"confidence": "2"'; Message = 'stronger confidence' },
            @{ Search = '"confidence": "1"'; Replace = '"confidence": "9"'; Message = 'unknown confidence' },
            @{ Search = '"confidence": "1", '; Replace = ''; Message = 'missing confidence' },
            @{ Search = '"evidence": ""'; Replace = '"other": ""'; Message = 'missing evidence' }
        )) {
        $changedReport = $exampleReport.Replace($changed.Search, $changed.Replace)
        $changedResult = Get-ZapDastResult -ReportJson $changedReport -Origin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium -Suppressions $conditional
        Assert-True (-not $changedResult.Passed -and $changedResult.UnsuppressedAtThreshold -eq 1) "$($changed.Message) must leave the High instance unsuppressed."
    }

    $secondHighReport = $exampleReport.Replace(
        '"count": "1",`n    "instances": [ { "uri": "http://localhost:8080/Account/Login?ReturnUrl=%2FLogin", "param": "ReturnUrl", "evidence": "" } ]',
        '"count": "2",`n    "instances": [ { "uri": "http://localhost:8080/Account/Login?ReturnUrl=%2FLogin", "param": "ReturnUrl", "evidence": "" }, { "uri": "http://localhost:8080/Account/Login?Other=%2FLogin", "param": "Other", "evidence": "" } ]')
    # Use structural mutation if line-ending normalization prevents the exact fixture replacement.
    if ($secondHighReport -eq $exampleReport) {
        $secondHighReport = $exampleReport.Replace('"count": "1",', '"count": "2",').Replace('"param": "ReturnUrl", "evidence": "" } ] },', '"param": "ReturnUrl", "evidence": "" }, { "uri": "http://localhost:8080/Account/Login?Other=%2FLogin", "param": "Other", "evidence": "" } ] },')
    }
    $secondHigh = Get-ZapDastResult -ReportJson $secondHighReport -Origin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium -Suppressions $conditional
    Assert-True (-not $secondHigh.Passed -and $secondHigh.Counts.High.Detected -eq 2 -and $secondHigh.Counts.High.Suppressed -eq 1 -and $secondHigh.Counts.High.Unsuppressed -eq 1) 'A second unmatched High instance must fail and be counted once.'

    $expired = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson @'
{ "suppressions": [ { "pluginId": "6", "urlPattern": "^http://localhost:8080/Account/Login\\?ReturnUrl=.*$", "parameter": "ReturnUrl", "confidence": "Low", "evidenceCondition": "empty", "rationale": "r", "owner": "o", "reviewBy": "2000-01-01", "reviewCondition": "c" } ] }
'@
    $expiredResult = Get-ZapDastResult -ReportJson $exampleReport -Origin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium -Suppressions $expired
    Assert-True (-not $expiredResult.Passed -and $expiredResult.ExpiredSuppressions.Count -eq 1 -and (ConvertTo-ZapDastMarkdown -Result $expiredResult -Origin $origin).Contains('Expired suppression')) 'An expired suppression must suppress nothing and be distinguished in the summary.'

    $noAlertsWithCanary = Get-ZapDastResult -ReportJson '{ "site": [ { "@name": "http://localhost:8080", "alerts": [] } ] }' -Origin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium
    $noAlertsMarkdown = ConvertTo-ZapDastMarkdown -Result $noAlertsWithCanary -Origin $origin
    Assert-True (-not $noAlertsWithCanary.Passed -and $noAlertsMarkdown.Contains('| High | 0 | 0 | 0 |') -and $noAlertsMarkdown.Contains('Scanner check: **MISSING**')) 'No alerts must show four zero rows and fail the scanner-check prerequisite.'

    $redacted = Get-ZapDastResult -ReportJson $canaryReport -UrlList @('https://user:secret@example.invalid/private/path?token=private-value') -Origin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium
    $redactedMarkdown = ConvertTo-ZapDastMarkdown -Result $redacted -Origin $origin
    Assert-True (-not $redacted.Passed -and -not $redactedMarkdown.Contains('secret') -and -not $redactedMarkdown.Contains('private-value') -and $redactedMarkdown.Contains('redacted')) 'Scope failures must redact credentials, path payloads, and query values.'

    $emptyList = ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson '{ "suppressions": [] }'
    Assert-True (@($emptyList).Count -eq 0) 'An empty suppressions array must load as an empty list.'

    $invalidSuppressions = @(
        'not json',
        '{ }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/x$", "rationale": "r", "owner": "o" } ] }',
        '{ "suppressions": [ { "pluginId": "abc", "urlPattern": "^http://localhost:8080/x$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "http://localhost:8080/x", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^.*/x$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/x(y$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        # Null or non-object entries.
        '{ "suppressions": [ null ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/x$", "rationale": "r", "owner": "o", "reviewCondition": "c" }, null ] }',
        '{ "suppressions": [ "^http://localhost:8080/x$" ] }',
        '{ "suppressions": null }',
        # Catch-alls rooted at the authorized origin, and patterns for any other origin.
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/(.*)$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/[^?]*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/\\w+$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/Z?.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/n.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^https?://localhost:8080/x$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://example.com/x$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        # Prefix catch-alls and other non-literal paths that dodge the fixed probes.
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/a.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/Account.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/Account/[A-Za-z]+$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/Account/Login|css/x$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/css/x.css$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/x\\$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/x\\?y|^http://localhost:8080/A.*$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }',
        '{ "suppressions": [ { "pluginId": "10038", "urlPattern": "^http://localhost:8080/x\\?(y|z)$", "rationale": "r", "owner": "o", "reviewCondition": "c" } ] }'
    )
    foreach ($invalid in $invalidSuppressions) {
        $threw = $false
        try {
            [void](ConvertTo-ZapSuppressionList -Origin $origin -SuppressionsJson $invalid)
        }
        catch {
            $threw = $true
        }

        Assert-True $threw "Invalid suppressions must throw: $invalid"
    }

    $processTestRoot = Join-Path ([IO.Path]::GetTempPath()) "ncat-zap-summary-$([guid]::NewGuid().ToString('N'))"
    try {
        $null = New-Item -ItemType Directory -Path $processTestRoot
        $reportFile = Join-Path $processTestRoot 'report.json'
        $urlsFile = Join-Path $processTestRoot 'urls.txt'
        $suppressionsFile = Join-Path $processTestRoot 'suppressions.json'
        $summaryFile = Join-Path $processTestRoot 'summary.md'
        Set-Content -LiteralPath $urlsFile -Value @($origin, $canaryUrl)
        Set-Content -LiteralPath $suppressionsFile -Value @'
{ "suppressions": [ { "pluginId": "6", "urlPattern": "^http://localhost:8080/Account/Login\\?ReturnUrl=.*$", "parameter": "ReturnUrl", "confidence": "Low", "evidenceCondition": "empty", "rationale": "r", "owner": "o", "reviewBy": "2099-01-01", "reviewCondition": "c" } ] }
'@
        Set-Content -LiteralPath $reportFile -Value $exampleReport
        & pwsh -NoLogo -NoProfile -NonInteractive -File $PSCommandPath -ReportPath $reportFile -UrlListPath $urlsFile -AllowedOrigin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium -SuppressionsPath $suppressionsFile -SummaryPath $summaryFile *> $null
        Assert-True ($LASTEXITCODE -eq 0) 'The process must exit zero for the passing worked example.'

        Set-Content -LiteralPath $reportFile -Value $exampleReport.Replace('"evidence": ""', '"evidence": "changed"')
        & pwsh -NoLogo -NoProfile -NonInteractive -File $PSCommandPath -ReportPath $reportFile -UrlListPath $urlsFile -AllowedOrigin $origin -CanaryUrl $canaryUrl -FailOnRisk Medium -SuppressionsPath $suppressionsFile -SummaryPath $summaryFile *> $null
        Assert-True ($LASTEXITCODE -ne 0) 'The process must return a non-zero outcome when a required suppression condition changes.'
    }
    finally {
        if (Test-Path -LiteralPath $processTestRoot) {
            Remove-Item -LiteralPath $processTestRoot -Recurse -Force
        }
    }

    # The failing child is expected and asserted; do not leak its native exit status to the workflow step.
    $global:LASTEXITCODE = 0

    if ($failures.Count -gt 0) {
        $failures | ForEach-Object { Write-Error -Message $_ -ErrorAction Continue }
        throw "Write-ZapDastSummary self-test failed with $($failures.Count) failure(s)."
    }

    Write-Host 'Write-ZapDastSummary self-test passed.'
}

if ($SelfTest) {
    Invoke-SelfTest
    return
}

if ([string]::IsNullOrWhiteSpace($ReportPath) -or -not (Test-Path -LiteralPath $ReportPath -PathType Leaf)) {
    throw "ZAP JSON report was not found: '$ReportPath'."
}

if ([string]::IsNullOrWhiteSpace($UrlListPath) -or -not (Test-Path -LiteralPath $UrlListPath -PathType Leaf)) {
    throw "ZAP URL export was not found: '$UrlListPath'."
}

$suppressions = @()
if (-not [string]::IsNullOrWhiteSpace($SuppressionsPath)) {
    if (-not (Test-Path -LiteralPath $SuppressionsPath -PathType Leaf)) {
        throw "Alert suppressions file was not found: '$SuppressionsPath'."
    }

    $suppressions = ConvertTo-ZapSuppressionList -Origin $AllowedOrigin -SuppressionsJson (Get-Content -LiteralPath $SuppressionsPath -Raw)
}

$result = Get-ZapDastResult `
    -ReportJson (Get-Content -LiteralPath $ReportPath -Raw) `
    -UrlList @(Get-Content -LiteralPath $UrlListPath) `
    -Origin $AllowedOrigin `
    -CanaryUrl $CanaryUrl `
    -CanaryPluginId $CanaryPluginId `
    -FailOnRisk $FailOnRisk `
    -Suppressions $suppressions

$summary = ConvertTo-ZapDastMarkdown -Result $result -Origin $AllowedOrigin
Write-Host $summary

if (-not [string]::IsNullOrWhiteSpace($SummaryPath)) {
    Add-Content -LiteralPath $SummaryPath -Value $summary -Encoding utf8
}

if ($result.ScopeViolations.Count -gt 0) {
    throw "ZAP requested $($result.ScopeViolations.Count) URL(s) outside the authorized origin '$AllowedOrigin'."
}

if (-not [string]::IsNullOrWhiteSpace($CanaryUrl) -and -not $result.CanaryDetected) {
    throw "Passive-scan canary was not detected: rule $CanaryPluginId raised no alert on '$CanaryUrl'. The passive scanner may not have analyzed the traffic, so this report cannot be treated as clean."
}

if ($result.GateViolations.Count -gt 0) {
    $names = ($result.GateViolations | ForEach-Object { "$($_.Risk) $($_.PluginId)" }) -join ', '
    throw "ZAP reported $($result.GateViolations.Count) unsuppressed alert type(s) at $FailOnRisk or higher: $names. Fix the application, or record a narrow suppression in .zap/alert-suppressions.json with a rationale, owner, and review condition."
}
