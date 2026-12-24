[CmdletBinding()]
param(
    [string]$PolicyPath,
    [string]$RepositoryRoot,
    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-SelfTest {
    $testRoot = Join-Path ([System.IO.Path]::GetTempPath()) "ncat-dco-$([guid]::NewGuid().ToString('N'))"
    $author = 'Test Author <author@example.test>'

    function Invoke-TestGit {
        $output = & git -C $testRoot -c user.name='Test Author' -c user.email='author@example.test' -c commit.gpgsign=false @args
        if ($LASTEXITCODE -ne 0) { throw "Self-test git command failed: $args" }
        return $output
    }

    try {
        New-Item -ItemType Directory -Path $testRoot | Out-Null
        Invoke-TestGit init --quiet
        Invoke-TestGit commit --quiet --allow-empty -m 'Base'
        $base = Invoke-TestGit rev-parse HEAD
        Invoke-TestGit commit --quiet --allow-empty -m 'Signed' -m "Signed-off-by: $author"
        $signed = Invoke-TestGit rev-parse HEAD
        Invoke-TestGit commit --quiet --allow-empty -m 'Unsigned'
        $unsigned = Invoke-TestGit rev-parse HEAD

        $record = @{ commit = $unsigned; signedOffBy = $author; certifiedOn = '2026-01-02' }
        $cases = @(
            @{ Name = 'no record'; Records = @(); Pass = $false }
            @{ Name = 'exact record'; Records = @($record); Pass = $true }
            @{ Name = 'record for another commit'; Records = @(@{ commit = $signed; signedOffBy = $author; certifiedOn = '2026-01-02' }); Pass = $false }
            @{ Name = 'different identity'; Records = @(@{ commit = $unsigned; signedOffBy = 'Someone Else <else@example.test>'; certifiedOn = '2026-01-02' }); Pass = $false }
            @{ Name = 'abbreviated hash'; Records = @(@{ commit = $unsigned.Substring(0, 7); signedOffBy = $author; certifiedOn = '2026-01-02' }); Pass = $false }
            @{ Name = 'missing date'; Records = @(@{ commit = $unsigned; signedOffBy = $author }); Pass = $false }
            @{ Name = 'duplicate record'; Records = @($record, $record); Pass = $false }
        )

        foreach ($case in $cases) {
            $testPolicy = Join-Path $testRoot 'policy.json'
            @{ version = 1; enforcementBaseCommit = $base; retroactiveSignOffs = $case.Records } |
                ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $testPolicy -Encoding utf8
            $passed = $true
            try {
                & $PSCommandPath -PolicyPath $testPolicy -RepositoryRoot $testRoot *> $null
                $passed = $LASTEXITCODE -eq 0
            }
            catch {
                $passed = $false
            }
            if ($passed -ne $case.Pass) {
                throw "DCO self-test '$($case.Name)' expected pass=$($case.Pass) but got pass=$passed."
            }
        }
        Write-Host "DCO validator self-test passed for $($cases.Count) cases."
    }
    finally {
        Remove-Item -LiteralPath $testRoot -Recurse -Force -ErrorAction SilentlyContinue
    }
}

if ($SelfTest) {
    Invoke-SelfTest
    exit 0
}

$repoRoot = if ($RepositoryRoot) { $RepositoryRoot } else { Split-Path -Parent $PSScriptRoot }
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

# An author may certify an already-published commit afterwards. Each record names one full commit hash and must match
# that commit's author exactly, so it cannot exempt a range of commits or certify on behalf of someone else.
$retroactiveSignOffs = @{}
if ($policy.PSObject.Properties['retroactiveSignOffs']) {
    foreach ($record in @($policy.retroactiveSignOffs)) {
        foreach ($field in 'commit', 'signedOffBy', 'certifiedOn') {
            if (-not $record.PSObject.Properties[$field] -or [string]::IsNullOrWhiteSpace($record.$field)) {
                throw "Each retroactive DCO sign-off must declare '$field'."
            }
        }
        if ($record.commit -cnotmatch '^[0-9a-f]{40}$') {
            throw "Retroactive DCO sign-off '$($record.commit)' must use the full 40-character lowercase commit hash."
        }
        if ($retroactiveSignOffs.ContainsKey($record.commit)) {
            throw "Retroactive DCO sign-off for '$($record.commit)' is declared more than once."
        }
        $retroactiveSignOffs[$record.commit] = ([string]$record.signedOffBy).Trim()
    }
}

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

        $hasRetroactiveSignOff = $retroactiveSignOffs.ContainsKey($commit) -and
            $retroactiveSignOffs[$commit].Equals($expectedIdentity, [StringComparison]::OrdinalIgnoreCase)

        if ($null -eq $matchingTrailer -and -not $hasRetroactiveSignOff) {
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
