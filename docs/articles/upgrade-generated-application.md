# Upgrade a Generated Application

Installing a newer template package never changes an application you already generated. To adopt template changes, compare the scaffold you started from with the scaffold the newer version produces, then apply that difference to your application and review it like any other change.

This guide uses three trees:

| Tree | What it is | Where it comes from |
|:---|:---|:---|
| **Original** | The untouched scaffold your application started from | Regenerated from the original package version |
| **Candidate** | The untouched scaffold from the newer version | Generated with the same name and options |
| **Application** | Your code, including local edits | Your repository |

Original to candidate is the **template change**. Original to application is your **local edits**. Comparing the candidate directly with your application mixes the two and makes your own work look like something to remove.

## When to stop

Everything here depends on a trustworthy original. Stop before applying anything when:

- you cannot establish the original package version, application name, `--authProvider`, or `--dbProvider`;
- the original package cannot be downloaded, or `dotnet nuget verify` reports an error or an unexpected content hash;
- the regenerated original differs from the commit that introduced the scaffold and you cannot explain every difference as a local edit; or
- the application has uncommitted changes, or does not pass its own restore, build, and tests before the upgrade.

`VersionPrefix` in the first committed `Directory.Build.props`, and the settings in the first committed `appsettings.json`, are useful clues to the version and options. They are not proof: confirm them by regenerating the scaffold and comparing it.

If the original cannot be verified, do not guess a version and continue. A wrong original produces a patch that can silently undo your edits or miss template fixes. Leave the application as it is, and port individual changes by hand from the [release notes](https://github.com/AsiBackbone/NetCoreApplicationTemplate/releases), testing each one as an ordinary change.

## Keep framework migrations separate

Upgrade within one major version first, and finish it. Moving from 2.x to 3.0 also changes the target framework from .NET 10 to .NET 11, along with SDK, configuration, and startup behavior. Treat that as its own change with its own review, following the [2.x to 3.0 Migration Guide](v2-to-v3-migration.md). The comparison steps below can still show you the template difference.

The worked example stays on .NET 10. It does not use 3.0.0, which was not yet published when the example was verified on 2026-12-24.

## Worked example: cookie and SQLite, 2.11.15 to 2.11.17

The example creates a disposable application, customizes it, and upgrades it. Version 2.11.16 was never published to NuGet.org, so these are consecutive published packages.

| Input | Value |
|:---|:---|
| Original package | `NetCoreApplicationTemplate` 2.11.15 |
| Original content hash | `vdNttsjYB/5tPHgrXfxcKfTc5IYbf24eghObNQRUy1Q1Z7t6li7GR6f9B36oqx3jO2+bVjywlZYdQ9pPLs/Czg==` |
| Candidate package | `NetCoreApplicationTemplate` 2.11.17 |
| Candidate content hash | `NFiCxSnPfqk6z8PrPkHD+CR0EoAPyabA8BqmOLzfZ18b+sEF9owuW5ziCchw6sDtSXoU+CF2QRYGtmDNqZswRw==` |
| Application name | `ContosoPortal` |
| Options | `--authProvider cookie --dbProvider sqlite` |
| SDK | .NET SDK 10.0.400 or a later 10.0.4xx patch |

You also need Git, with a user name and email configured, and PowerShell 7. Run the blocks in order in one session. Start in a new directory outside any repository, so that another `global.json` or `nuget.config` does not apply:

```powershell
New-Item -ItemType Directory -Path ncat-upgrade | Out-Null
Set-Location ncat-upgrade
```

### 1. Download and verify both packages

```powershell
dotnet package download NetCoreApplicationTemplate@2.11.15 NetCoreApplicationTemplate@2.11.17 --output packages
$original = './packages/netcoreapplicationtemplate/2.11.15/netcoreapplicationtemplate.2.11.15.nupkg'
$candidate = './packages/netcoreapplicationtemplate/2.11.17/netcoreapplicationtemplate.2.11.17.nupkg'
dotnet nuget verify --all $original $candidate
```

Compare the reported content hashes with the table. For your own application, record the hashes you see so the next upgrade can check them.

### 2. Generate the original and the candidate

Use the same name and options for both. Separate template hives keep the two versions apart and leave your installed templates alone:

```powershell
$hives = Join-Path $PWD 'hives'
dotnet new install $original --debug:custom-hive "$hives/original"
dotnet new install $candidate --debug:custom-hive "$hives/candidate"

$options = @('--name', 'ContosoPortal', '--authProvider', 'cookie', '--dbProvider', 'sqlite', '--skipRestore', 'true')
dotnet new netcoreapp-template @options --output original --debug:custom-hive "$hives/original"
dotnet new netcoreapp-template @options --output candidate --debug:custom-hive "$hives/candidate"
```

Do not build in these two directories. They must stay exactly as generated.

### 3. Create the example application

Skip this step for a real application. It stands in for the repository you already have: one commit that introduces the scaffold, then a commit with two local edits, a customized landing page and the application's own version number.

```powershell
dotnet new netcoreapp-template @options --output ContosoPortal --debug:custom-hive "$hives/original"
git init --initial-branch=main ContosoPortal
git -C ContosoPortal add --all
git -C ContosoPortal commit --quiet --message 'Generate application from NCAT 2.11.15'
git -C ContosoPortal tag scaffold

$page = 'src/ContosoPortal.Web/Pages/Index.cshtml'
$props = 'Directory.Build.props'
(Get-Content -Raw "ContosoPortal/$page") -replace 'A reusable, production-oriented', 'The Contoso customer portal, a production-oriented' |
    Set-Content -NoNewline "ContosoPortal/$page"
(Get-Content -Raw "ContosoPortal/$props") -replace '2\.11\.15', '1.4.0' |
    Set-Content -NoNewline "ContosoPortal/$props"
Push-Location ContosoPortal
dotnet restore ContosoPortal.slnx --force-evaluate
Pop-Location
git -C ContosoPortal add --all
git -C ContosoPortal commit --quiet --message 'Customize landing page and application version'
```

The restore is needed because the test project's lock file records the version of the application's own Infrastructure project.

The generated `RootEndpointTests` checks some of the landing page's text. If your customization changes text that a generated test checks, update that test in the same commit so the application passes before you upgrade it.

### 4. Record the working state

For an existing application, run the commands from the parent of the repository. Substitute your directory, solution, project paths, and upgrade branch throughout. Replace `scaffold` with the commit that introduced the scaffold and set `$page` to a customized page relative to the repository root. Use a unique tag in place of `pre-upgrade` for each upgrade. Stop if the tag already exists or if the status command prints anything.

```powershell
git -C ContosoPortal status --porcelain
git -C ContosoPortal tag pre-upgrade

Push-Location ContosoPortal
dotnet restore ContosoPortal.slnx --locked-mode
dotnet build ContosoPortal.slnx --configuration Release --no-restore
dotnet test --solution ContosoPortal.slnx --configuration Release --no-build --no-restore
Pop-Location
```

The disposable example has no Git remote, so its builds report a "has no remote" warning. That is expected here.

Back up any local or deployed database separately. Git does not protect it. For SQLite, stop the application first and copy the database file together with any `-wal` and `-shm` files beside it.

### 5. Prove the original matches

Store both generated trees in a disposable comparison repository. Going through Git applies the scaffold's own line-ending rules, so line endings do not appear as differences.

```powershell
git init --bare compare.git
git --git-dir=compare.git --work-tree=original add --all
git --git-dir=compare.git --work-tree=original commit --quiet --message 'Original 2.11.15'
git --git-dir=compare.git tag original
git --git-dir=compare.git --work-tree=candidate add --all
git --git-dir=compare.git --work-tree=candidate commit --quiet --message 'Candidate 2.11.17'
git --git-dir=compare.git tag candidate

git --git-dir=compare.git fetch --quiet --no-tags ./ContosoPortal scaffold
git --git-dir=compare.git diff --stat --exit-code original FETCH_HEAD
```

No output and exit code 0 mean the original is verified. If files are listed, account for every one before continuing, or [stop](#when-to-stop).

### 6. Review the template change and your local edits

```powershell
git --git-dir=compare.git diff original candidate
git -C ContosoPortal diff --stat scaffold pre-upgrade
```

The first command shows what the template changed. Here that is three files:

| File | Template change |
|:---|:---|
| `Dockerfile` | Refreshes the SDK image digest and installs fixed Azure Linux packages |
| `Directory.Build.props` | Raises the template's version from 2.11.15 to 2.11.17 |
| `tests/ContosoPortal.Web.Tests/packages.lock.json` | Records that same version for the Infrastructure project |

The second command shows what you changed: the landing page, `Directory.Build.props`, and the same lock file. Files in both lists need a decision. Files in only one do not conflict.

Read the [release notes](https://github.com/AsiBackbone/NetCoreApplicationTemplate/releases) for every version in the range as well. A diff shows what changed, not what you must configure or deploy differently.

### 7. Apply the change in a separate worktree

A worktree puts the upgrade in its own directory and branch, so your working copy stays usable throughout:

```powershell
git --git-dir=compare.git diff --binary --full-index --output=template.patch original candidate
git -C ContosoPortal fetch --quiet --no-tags ../compare.git original
git -C ContosoPortal worktree add ../ContosoPortal-upgrade -b upgrade/ncat-2.11.17 pre-upgrade
git -C ContosoPortal-upgrade apply --3way ../template.patch
git -C ContosoPortal-upgrade status --short
```

The fetch gives Git the original file contents it needs for a three-way merge. It does not change any branch.

Git applies `Dockerfile` cleanly, then exits with code 1 because of conflicts in `Directory.Build.props` and the lock file. The conflicts are expected: both sides changed the version. `UU` marks each unresolved file.

### 8. Resolve conflicts

Decide file by file, using the review from step 6:

- **Version numbers.** Keep the application's. The template's version describes the template, not your application.
- **Customized pages and code.** Keep your edits and add the template's change around them. Edit the conflict markers by hand; do not take either side wholesale when both contain real changes.
- **Lock files.** Do not merge them by hand. Start from the application's copy and let restore regenerate it.

When the template changes package versions, follow [Reconcile Dependencies and Lock Files](dependency-reconciliation.md) for this step. Taking the application's copy of `Directory.Packages.props` would discard those updates without an error.

In this example the version is the *only* template change in both conflicting files, so keeping the application's copy loses nothing:

```powershell
$props = 'Directory.Build.props'
$lock = 'tests/ContosoPortal.Web.Tests/packages.lock.json'
git -C ContosoPortal-upgrade checkout --ours -- $props $lock
Push-Location ContosoPortal-upgrade
dotnet restore ContosoPortal.slnx --force-evaluate
Pop-Location
git -C ContosoPortal-upgrade add -- Dockerfile $props '*packages.lock.json'
git -C ContosoPortal-upgrade diff --cached --check
git -C ContosoPortal-upgrade diff --cached --stat
```

Run restore inside the worktree so the SDK uses its `global.json`. Stage every lock file, because restore rewrites their line endings and Git would otherwise list them as modified. Only `Dockerfile` should be listed. When a template release changes package versions, the regenerated lock files appear too. Check that they contain those updates and nothing unexpected.

Confirm the customized page is unchanged. This prints nothing and returns exit code 0:

```powershell
git -C ContosoPortal-upgrade diff --cached --exit-code pre-upgrade -- $page
```

This release did not touch the page. If a release does, that command shows the template's change to it. Check that your edits are still there.

### 9. Validate and commit

```powershell
Push-Location ContosoPortal-upgrade
dotnet restore ContosoPortal.slnx --locked-mode
dotnet build ContosoPortal.slnx --configuration Release --no-restore
dotnet test --solution ContosoPortal.slnx --configuration Release --no-build --no-restore
git status --short
Pop-Location
```

Only the staged `Dockerfile` should be listed. An additional modified lock file means restore was not reproducible; resolve that first.

These tests do not cover everything a template can change. This release changes only the container build, so also build the image and check `/health/live` as described in [Docker Development](docker.md). When migrations change, test them against a copy of your data.

Commit once validation passes. Recording the inputs gives the next upgrade a verified starting point:

```powershell
git -C ContosoPortal-upgrade commit --quiet --message 'Upgrade NCAT scaffold from 2.11.15 to 2.11.17' --message 'Name: ContosoPortal. Options: authProvider=cookie, dbProvider=sqlite.'
```

Review and merge the branch through your normal process. For the example:

```powershell
git -C ContosoPortal merge --no-ff --no-edit upgrade/ncat-2.11.17
```

For the *next* upgrade, the original is a fresh 2.11.17 scaffold. Your repository has no commit that matches it exactly, so in step 5 compare it with this upgrade commit and expect to see only your local edits. If you upgrade regularly, a [baseline branch](baseline-branch.md) keeps a matching commit for every version.

## Roll back

Choose the section that matches how far the upgrade got.

### Before merging

Nothing outside the upgrade worktree has changed. The following discards the upgrade branch and everything uncommitted in that worktree, so save anything you want to keep first:

```powershell
git -C ContosoPortal worktree remove --force ../ContosoPortal-upgrade
git -C ContosoPortal branch -D upgrade/ncat-2.11.17
```

### After merging

Revert the merge instead of rewriting shared history. `HEAD` is the merge commit in this example. If other work followed, use the merge commit's actual hash. On a shared branch, prepare the revert on a new branch and follow your normal review process.

```powershell
git -C ContosoPortal revert --no-edit -m 1 HEAD
```

If your process squashes pull requests, revert that single commit without `-m 1`. To retry the upgrade later, revert the revert first; merging the old branch again does not bring its changes back.

### Confirm the restored state

After either rollback, compare with the tag from step 4 and repeat the validation:

```powershell
git -C ContosoPortal status --porcelain
git -C ContosoPortal diff --exit-code pre-upgrade HEAD

Push-Location ContosoPortal
dotnet restore ContosoPortal.slnx --locked-mode
dotnet build ContosoPortal.slnx --configuration Release --no-restore
dotnet test --solution ContosoPortal.slnx --configuration Release --no-build --no-restore
Pop-Location
```

The status and diff commands print nothing when the original working state is back. If other work was merged after the upgrade, the diff shows that work and nothing from the template.

### After deploying

Redeploy the previously tested build artifact or image. Reverting source does not undo a database migration, so confirm that the earlier version works with the current schema, or restore the backup and accept the loss of newer data. Installing an older template package changes neither your source nor your database.

## Clean up

Delete the `ncat-upgrade` directory when you finish the example. For a real application, remove the upgrade worktree with `git worktree remove`, and keep the package versions, content hashes, name, and options with your upgrade record.
