[CmdletBinding()]
param(
    [string]$PolicyPath
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent $PSScriptRoot
if (-not $PolicyPath) {
    $PolicyPath = Join-Path $repoRoot '.dco.json'
}
elseif (-not [System.IO.Path]::IsPathRooted($PolicyPath)) {
    $PolicyPath = Join-Path $repoRoot $PolicyPath
}

if (-not (Test-Path -LiteralPath $PolicyPath -PathType Leaf)) {
    throw "DCO policy file was not found: $PolicyPath"
}

$policy = Get-Content -LiteralPath $PolicyPath -Raw | ConvertFrom-Json
if ($policy.version -ne 1 -or [string]::IsNullOrWhiteSpace($policy.enforcementBaseCommit)) {
    throw "DCO policy file must declare version 1 and a non-empty enforcementBaseCommit."
}

$baseCommit = [string]$policy.enforcementBaseCommit
$failures = [System.Collections.Generic.List[string]]::new()

Push-Location $repoRoot
try {
    & git cat-file -e "$baseCommit^{commit}"
    if ($LASTEXITCODE -ne 0) {
        throw "DCO enforcement base commit '$baseCommit' is not available. Checkout with full history."
    }

    & git merge-base --is-ancestor $baseCommit HEAD
    if ($LASTEXITCODE -ne 0) {
        throw "DCO enforcement base commit '$baseCommit' is not an ancestor of HEAD."
    }

    # The prospective boundary belongs to this long-lived branch. Follow its first-parent history so commits brought
    # in by a merge remain governed by their source branch instead of being retroactively subjected to this branch's
    # later DCO adoption. Direct branch commits remain in scope, and merge commits are still inspected below only to
    # identify and skip the repository-integration commit itself.
    $commits = @(& git rev-list --reverse --first-parent "$baseCommit..HEAD")
    if ($LASTEXITCODE -ne 0) {
        throw 'Unable to enumerate commits subject to DCO enforcement.'
    }

    foreach ($commit in $commits) {
        $parentLine = (& git rev-list --parents -n 1 $commit) -join ''
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to read parents for commit '$commit'."
        }

        # Repository-platform merge commits combine already-reviewed commits and do not represent a new human patch.
        if (($parentLine -split '\s+').Count -gt 2) {
            continue
        }

        $authorName = ((& git show -s --format='%an' $commit) -join "`n").Trim()
        $authorEmail = ((& git show -s --format='%ae' $commit) -join "`n").Trim()
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to read the author for commit '$commit'."
        }

        # Dependabot and repository automation are not legal persons making an independent contribution.
        $isAutomation = $authorName -match '(?i)\[bot\]$' -or
            $authorEmail -match '(?i)(github-actions|dependabot|ncat-release-pr-automation)(\[bot\])?@'
        if ($isAutomation) {
            continue
        }

        $message = ((& git show -s --format='%B' $commit) -join "`n")
        if ($LASTEXITCODE -ne 0) {
            throw "Unable to read the message for commit '$commit'."
        }

        $expectedIdentity = "$authorName <$authorEmail>"
        $matchingTrailer = [regex]::Matches(
            $message,
            '(?im)^Signed-off-by:\s*(?<identity>.+?)\s*$') |
            Where-Object {
                $_.Groups['identity'].Value.Trim().Equals(
                    $expectedIdentity,
                    [StringComparison]::OrdinalIgnoreCase)
            } |
            Select-Object -First 1

        if ($null -eq $matchingTrailer) {
            $shortCommit = (& git rev-parse --short $commit) -join ''
            $failures.Add("$shortCommit must contain 'Signed-off-by: $expectedIdentity'.")
        }
    }
}
finally {
    Pop-Location
}

if ($failures.Count -gt 0) {
    $failures | ForEach-Object { Write-Error $_ -ErrorAction Continue }
    exit 1
}

Write-Host "DCO validation passed for $($commits.Count) commit(s) after $baseCommit."
