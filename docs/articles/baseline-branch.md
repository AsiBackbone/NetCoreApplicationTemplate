# Keep a Template Baseline

[Upgrade a Generated Application](upgrade-generated-application.md) compares the scaffold you started from with the scaffold a newer version produces. This guide covers two ways to keep that comparison, and how to review it separately from the work of adopting it.

Both are optional. Generated applications do not need a baseline branch, the template never creates one, and nothing in NCAT reads or changes your repository settings.

## Choose an approach

| | Two-directory comparison | Protected baseline branch |
|:---|:---|:---|
| **What you keep** | Package version, content hash, name, and options | The same record, plus every generated scaffold as a branch commit and tag |
| **Setup** | None | One branch, one tag per version, and two rulesets |
| **Reviews per upgrade** | One, on your application | Two: the template change, then its integration |
| **Suits** | Occasional upgrades or a single maintainer | Regular upgrades, several reviewers, or a need to show later what came from the template |

Start with the two-directory comparison. You can add a branch later, provided you can still reproduce the original scaffold.

## Two-directory comparison

Follow steps 1 and 2 of the [upgrade guide](upgrade-generated-application.md#1-download-and-verify-both-packages) to generate the `original` and `candidate` directories, then compare them:

```powershell
git diff --no-index --stat -- original candidate
git diff --no-index -- original candidate
```

Exit code 1 means the directories differ, which is expected here. The output contains only template changes, because neither directory has ever held your code. Continue with step 3 of the upgrade guide, and delete both directories afterwards.

With a checkout of the NCAT repository, `eng/Compare-TemplateVersions.ps1` generates both scaffolds and [reports the differences](template-packaging.md#compare-two-template-versions) in one command.

## Protected baseline branch

The branch `ncat-baseline` holds generated output and nothing else. Each commit is one template version, marked with a tag that never moves. Your application's work stays on `main`.

```mermaid
gitGraph
    commit id: "Scaffold 2.11.15" tag: "ncat/v2.11.15"
    branch ncat-baseline
    checkout main
    commit id: "Customize page"
    commit id: "Set app version"
    checkout ncat-baseline
    commit id: "Scaffold 2.11.17" tag: "ncat/v2.11.17"
    checkout main
    branch upgrade/ncat-2.11.17
    cherry-pick id: "Scaffold 2.11.17"
    checkout main
    merge upgrade/ncat-2.11.17 id: "Adopt 2.11.17"
```

| Ref | Contents | Changes through |
|:---|:---|:---|
| `ncat-baseline` | Exact scaffolds, one commit per version | A baseline pull request |
| `ncat/v<version>` | The scaffold for that version | Nothing; created once |
| `baseline/ncat-<version>` | A proposed scaffold, one commit ahead of `ncat-baseline` | Regeneration only |
| `upgrade/ncat-<version>` | The template change applied to your application | Normal development |

Three rules keep the baseline useful:

- Never edit it by hand, even to fix a defect in the template. Fix that in the application.
- Never merge `main` into it, and never point Dependabot or other update tools at it.
- Always generate it with the same application name and options.

The rest of this guide continues the upgrade guide's `ContosoPortal` example. Run [steps 1 to 4](upgrade-generated-application.md#worked-example-cookie-and-sqlite-21115-to-21117) there first, then run these blocks in the same PowerShell session and directory.

### 1. Generate the candidate twice

```powershell
dotnet new netcoreapp-template @options --output candidate-repeat --debug:custom-hive "$hives/candidate"
```

If two runs with the same inputs differ, every refresh would contain noise that hides the real change. Step 3 checks this.

### 2. Create the baseline

Do this once per application. The function below turns a generated directory into a Git tree and returns the tree's ID. Git applies the scaffold's own `.gitattributes`, so line endings are normalized, and two directories have the same ID only when every path and file matches. It uses a temporary index, so your branch, staged changes, and files are not touched.

```powershell
function Get-ScaffoldTree {
    param([string] $Repository, [string] $Directory)

    $workTree = (Resolve-Path -LiteralPath $Directory -ErrorAction Stop).Path
    $index = Join-Path ([IO.Path]::GetTempPath()) ([IO.Path]::GetRandomFileName())
    $previousIndex = $env:GIT_INDEX_FILE
    $env:GIT_INDEX_FILE = $index
    try {
        git -C $Repository -c core.safecrlf=false "--work-tree=$workTree" add --all --force
        if ($LASTEXITCODE -ne 0) { throw "Could not read $Directory." }
        $tree = git -C $Repository write-tree
        if ($LASTEXITCODE -ne 0) { throw "Could not write a tree for $Directory." }
        $tree
    }
    finally {
        $env:GIT_INDEX_FILE = $previousIndex
        Remove-Item -LiteralPath $index -ErrorAction Ignore
    }
}
```

If the commit that introduced the scaffold is untouched, start the baseline there:

```powershell
& {
    $originalTree = Get-ScaffoldTree ContosoPortal original
    if ($originalTree -ne (git -C ContosoPortal rev-parse 'scaffold^{tree}')) {
        throw 'The scaffold commit is not a pristine 2.11.15 scaffold.'
    }
    else {
        git -C ContosoPortal branch ncat-baseline scaffold
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the baseline branch.' }
        git -C ContosoPortal tag --annotate ncat/v2.11.15 ncat-baseline --message 'Pristine NCAT 2.11.15 scaffold'
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the original tag.' }
    }
}
```

If that commit already contained local edits, and you can [account for every one](upgrade-generated-application.md#when-to-stop), start the baseline from the regenerated scaffold instead. It gets its own root commit, and the remaining steps work the same way:

<!-- Alternative to the previous block; do not run both. -->
```powershell
& {
    $originalTree = Get-ScaffoldTree ContosoPortal original
    $root = git -C ContosoPortal commit-tree $originalTree -m 'Scaffold from NCAT 2.11.15'
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the baseline root.' }
    git -C ContosoPortal branch ncat-baseline $root
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the baseline branch.' }
    git -C ContosoPortal tag --annotate ncat/v2.11.15 ncat-baseline --message 'Pristine NCAT 2.11.15 scaffold'
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the original tag.' }
}
```

In a hosted repository, push the branch and the tag, then add the [protection settings](#sample-protection-settings).

### 3. Prepare the refresh

This function checks everything before it creates a branch. It stops if the baseline has moved since its tag, if the regenerated original does not match the tag, or if the two candidates differ.

```powershell
function New-BaselineRefresh {
    param(
        [string] $Repository, [string] $OldVersion, [string] $NewVersion,
        [string] $Original, [string] $Candidate, [string] $CandidateRepeat,
        [string] $Baseline = 'ncat-baseline'
    )

    $oldCommit = git -C $Repository rev-parse --verify "refs/tags/ncat/v$OldVersion^{commit}"
    if ($LASTEXITCODE -ne 0) { throw "Tag ncat/v$OldVersion was not found." }
    if ((git -C $Repository rev-parse --verify "$Baseline^{commit}") -ne $oldCommit) {
        throw "$Baseline is not at ncat/v$OldVersion."
    }

    $oldTree = Get-ScaffoldTree $Repository $Original
    if ($oldTree -ne (git -C $Repository rev-parse "$oldCommit^{tree}")) {
        git -C $Repository diff --stat $oldCommit $oldTree | Out-Host
        throw "The regenerated original does not match ncat/v$OldVersion. Refresh stopped."
    }

    $newTree = Get-ScaffoldTree $Repository $Candidate
    $repeatTree = Get-ScaffoldTree $Repository $CandidateRepeat
    if ($newTree -ne $repeatTree) {
        git -C $Repository diff --stat $newTree $repeatTree | Out-Host
        throw 'The two candidate scaffolds differ. Refresh stopped.'
    }

    $commit = git -C $Repository commit-tree $newTree -p $oldCommit -m "Refresh NCAT baseline from $OldVersion to $NewVersion"
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the baseline commit.' }
    git -C $Repository branch "baseline/ncat-$NewVersion" $commit
    if ($LASTEXITCODE -ne 0) { throw "Could not create baseline/ncat-$NewVersion." }
    "Created baseline/ncat-$NewVersion with tree $newTree"
}
```

First see it refuse a bad input. This copy of the original has one extra line, as if someone had edited the scaffold:

```powershell
Copy-Item -Recurse original original-edited
Add-Content original-edited/README.md 'A local edit.'
try {
    New-BaselineRefresh ContosoPortal 2.11.15 2.11.17 original-edited candidate candidate-repeat
}
catch {
    "Stopped: $_"
}
git -C ContosoPortal branch --list 'baseline/*'
```

It lists `README.md`, reports that the refresh stopped, and the last command prints nothing because no branch was created. Now run it with the real inputs:

```powershell
New-BaselineRefresh ContosoPortal 2.11.15 2.11.17 original candidate candidate-repeat
```

In a hosted repository, run `git fetch origin --tags` first and add `-Baseline origin/ncat-baseline`, so the check uses the shared branch rather than your local copy.

If the function stops with your own inputs, do not edit the baseline to make it pass. Check the package version, content hash, name, and options. If someone changed the baseline by hand, revert that through a pull request to `ncat-baseline`, or [stop](upgrade-generated-application.md#when-to-stop) and port changes manually.

### 4. Review the baseline on its own

```powershell
git -C ContosoPortal diff --stat ncat-baseline baseline/ncat-2.11.17
git -C ContosoPortal diff ncat-baseline baseline/ncat-2.11.17
```

This shows the three template changes [described in the upgrade guide](upgrade-generated-application.md#6-review-the-template-change-and-your-local-edits). The customized landing page and the application version 1.4.0 are absent. You can confirm that the page differs in your application but not in the baseline:

```powershell
git -C ContosoPortal diff --stat scaffold main -- $page
git -C ContosoPortal diff --exit-code ncat-baseline baseline/ncat-2.11.17 -- $page
```

Push `baseline/ncat-2.11.17` and open a pull request **into `ncat-baseline`**, not `main`. Put the package versions and content hashes, the name and options, and the result of step 3 in the description.

Reviewers answer one question: is this exactly what the template generates? They should:

- regenerate the scaffold themselves, or rely on a colleague's independent run, rather than only read the diff;
- confirm that no application files appear;
- look closely at `.gitattributes` changes, because they affect how every other file is stored; and
- note anything the application must handle, without changing generated files here.

Whether to *adopt* the change is a question for the integration pull request.

### 5. Merge and tag

The example has no hosting service, so a fast-forward stands in for merging the pull request:

```powershell
git -C ContosoPortal push . baseline/ncat-2.11.17:ncat-baseline
```

A squash merge creates a new commit. Verify its tree and its complete parent list, then tag the exact commit you checked. In a hosted repository, run `git -C ContosoPortal fetch origin --tags` first, stop if it fails, and set `$mergedRef` to `refs/remotes/origin/ncat-baseline` below. Push the new tag only after the block succeeds.

```powershell
& {
    $mergedRef = 'refs/heads/ncat-baseline'
    $mergedCommit = git -C ContosoPortal rev-parse --verify "$mergedRef^{commit}"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot resolve the merged baseline.' }
    $oldCommit = git -C ContosoPortal rev-parse --verify 'refs/tags/ncat/v2.11.15^{commit}'
    if ($LASTEXITCODE -ne 0) { throw 'Cannot resolve the original tag.' }
    $mergedTree = git -C ContosoPortal rev-parse --verify "$mergedCommit^{tree}"
    if ($LASTEXITCODE -ne 0) { throw 'Cannot read the merged tree.' }
    $parents = git -C ContosoPortal show -s --format=%P $mergedCommit
    if ($LASTEXITCODE -ne 0 -or $parents -ne $oldCommit) {
        throw 'The only parent of the merged baseline must be ncat/v2.11.15.'
    }
    if ($mergedTree -ne (Get-ScaffoldTree ContosoPortal candidate)) {
        throw 'The merged baseline is not the 2.11.17 scaffold.'
    }
    git -C ContosoPortal tag --annotate ncat/v2.11.17 $mergedCommit --message 'Pristine NCAT 2.11.17 scaffold'
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the new tag. Stop before integration.' }
}
```

### 6. Integrate into the application

Use a separate worktree and branch from `main`, as in the upgrade guide, and cherry-pick the tagged commit:

```powershell
git -C ContosoPortal worktree add ../ContosoPortal-upgrade -b upgrade/ncat-2.11.17 main
git -C ContosoPortal-upgrade cherry-pick -x ncat/v2.11.17
git -C ContosoPortal-upgrade status --short
```

A cherry-pick applies only that version's change and works whether or not the two branches share history. It also works when `main` accepts only squash merges, where the link a normal merge records would be lost.

Git applies `Dockerfile` and stops with conflicts in `Directory.Build.props` and the test project's lock file, because both sides changed the version.

#### Resolve integration conflicts

For each conflicted file, compare what the template changed with what you changed:

```powershell
$props = 'Directory.Build.props'
git -C ContosoPortal-upgrade diff ncat/v2.11.15 ncat/v2.11.17 -- $props
git -C ContosoPortal-upgrade diff ncat/v2.11.15 main -- $props
```

| Conflict | Resolution |
|:---|:---|
| Application identity, such as version numbers and repository URLs | Keep the application's values, and adopt any other template change in the file |
| Code, pages, or configuration changed on both sides | Edit the conflict markers so the result has your edit and the template's change |
| Package versions | Usually keep the higher version within the same major version; treat a major update as separate work |
| Lock files | Keep the application's copy, then regenerate it with restore |
| File you deleted, changed by the template | Keep it deleted with `git rm` if you replaced it on purpose, after checking whether your replacement needs the same fix |
| File you changed, deleted by the template | Find out why it was removed before you keep or delete it |

During a cherry-pick, `--ours` is your application and `--theirs` is the template. Taking a whole side discards the other side's changes to that file, so do it only after the comparison shows there is nothing to lose. Here the version is the template's only change to both files:

```powershell
$lock = 'tests/ContosoPortal.Web.Tests/packages.lock.json'
git -C ContosoPortal-upgrade checkout --ours -- $props $lock
Push-Location ContosoPortal-upgrade
dotnet restore ContosoPortal.slnx --force-evaluate
Pop-Location
git -C ContosoPortal-upgrade add -- $props '*packages.lock.json'
git -C ContosoPortal-upgrade diff --cached --check
git -C ContosoPortal-upgrade diff --cached --stat
```

Only `Dockerfile` should be listed. Finish the cherry-pick, keeping the prepared message:

```powershell
git -C ContosoPortal-upgrade -c core.editor=true cherry-pick --continue
```

To start over before this point, run `git cherry-pick --abort` in the worktree. If you find a problem in the template itself, fix it on this branch and leave the baseline alone.

#### Validate and review

```powershell
Push-Location ContosoPortal-upgrade
dotnet restore ContosoPortal.slnx --locked-mode
dotnet build ContosoPortal.slnx --configuration Release --no-restore
dotnet test --solution ContosoPortal.slnx --configuration Release --no-build --no-restore
git status --short
git diff --stat ncat/v2.11.17 HEAD
Pop-Location
```

The status command prints nothing. The last command lists every difference between your application and the new scaffold, which should be your own edits and nothing else: here, the landing page, `Directory.Build.props`, and the lock file.

Open a second pull request, **into `main`**. Link the baseline pull request, and say how you resolved each conflict. Reviewers can now concentrate on those decisions. If you squash it, keep the `cherry picked from commit` line in the message so that `main` records which baseline it adopted.

To undo the integration, follow [Roll back](upgrade-generated-application.md#roll-back) in the upgrade guide. Leave the baseline and its tag in place. They record what the template generated, not what your application adopted.

## Sample protection settings

These are starting points for GitHub rulesets. You decide whether to use them, and your repository administrators apply them. Save each sample as a `.json` file, then select **Settings > Rulesets > Rulesets > New ruleset > Import a ruleset**. Review the imported rules before you create the ruleset. GitHub's [ruleset documentation](https://docs.github.com/en/repositories/configuring-branches-and-merges-in-your-repository/managing-rulesets/about-rulesets) lists which plans support them. Other hosting services have equivalent settings.

Create the baseline branch and push its first tag before you turn these on.

### Baseline branch

Changes arrive only through pull requests, history stays linear, and the branch cannot be deleted or force-pushed:

```json
{
  "name": "NCAT baseline branch",
  "target": "branch",
  "enforcement": "active",
  "conditions": {
    "ref_name": {
      "include": ["refs/heads/ncat-baseline"],
      "exclude": []
    }
  },
  "bypass_actors": [],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "required_linear_history" },
    {
      "type": "pull_request",
      "parameters": {
        "required_approving_review_count": 1,
        "dismiss_stale_reviews_on_push": true,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": true,
        "allowed_merge_methods": ["squash"]
      }
    }
  ]
}
```

If you are the only maintainer, set `required_approving_review_count` to `0`, because you cannot approve your own pull request.

Do not add required status checks. The scaffold contains no GitHub Actions workflows, so a check that depends on one never reports on a baseline pull request and blocks the merge. Run your required checks on the integration pull request.

### Version tags

Anyone who can push may create a new version tag, but nobody can move or delete an existing one:

```json
{
  "name": "NCAT version tags",
  "target": "tag",
  "enforcement": "active",
  "conditions": {
    "ref_name": {
      "include": ["refs/tags/ncat/v*"],
      "exclude": []
    }
  },
  "bypass_actors": [],
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "update" }
  ]
}
```

With no bypass list, correcting a wrong tag means an administrator must disable the ruleset temporarily. That is why step 5 checks the commit first.

## Clean up

After the integration is merged, remove the worktree and the two working branches. Keep `ncat-baseline` and every `ncat/v*` tag. If you squashed the pull requests, Git does not see the working branches as merged, so deleting them locally needs `git branch -D`.
