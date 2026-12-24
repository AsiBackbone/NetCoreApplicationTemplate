# ADR-0007: Keep generation metadata outside the template

## Status

Accepted on 2026-12-24 for the 3.0.0 release line.

Decision owner: [@cdcavell](https://github.com/cdcavell), repository and package publishing owner.

This record evaluates [issue #811](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/811). It changes no template option, package content, or generated output. Any implementation needs its own decision.

## Context

To compare or upgrade a generated application, its maintainers must first regenerate the original scaffold. That takes the package version, the application name, `--authProvider`, and `--dbProvider`. The [upgrade guide](../articles/upgrade-generated-application.md#when-to-stop) tells them to stop when any of these cannot be established.

A generated application does not state these inputs. `VersionPrefix` and `appsettings.json` give clues, but both are application files that maintainers are expected to edit.

Recording the inputs therefore improves reproducibility. The open question is who writes the record:

- **An opt-in file.** The template writes the inputs into the application when a new option is set.
- **An external maintenance record.** The application's maintainers keep the inputs with their own upgrade records, such as in a repository document, a baseline tag message, or the upgrade pull request.

## Decision

1. **Decline** an opt-in metadata file and the template option it needs.
2. **Recommend** an external maintenance record, in the form shown below, for teams that want a structured one. It stays optional. NCAT does not create, read, or require it.

The deciding points are:

| Question | Opt-in file | External record |
|:---|:---|:---|
| Can it hold the package's content hash? | A value baked into the package changes its hash. Recording the final hash requires an external input or a separate step after packaging | Yes |
| Can it hold the scaffold's tree ID? | Including the ID in the file changes the tree. Excluding the file would require a different comparison rule | Yes, for the complete pristine tree |
| Does it cover applications that already exist? | No. Published packages reject the new option | Yes, once the inputs are verified |
| Does it change the template? | Adds an option and a file, and doubles the option combinations to test | No |
| Is it written automatically? | Yes, when the option is set | No. Someone must write it |
| How does it go stale? | A patch can update the version even when other changes were skipped | Someone forgets to update it. An older record may still reproduce its own scaffold, so check the application's upgrade history |

An opt-in file saves some typing, but only for people who already know to ask for it. They could write the external record at the same moment, and that record can be checked.

### Sample record

This record describes the original scaffold that `eng/Test-TemplateUpgrade.ps1` generates:

```json
{
  "schemaVersion": 1,
  "packageId": "NetCoreApplicationTemplate",
  "packageVersion": "2.11.17",
  "packageContentHash": "NFiCxSnPfqk6z8PrPkHD+CR0EoAPyabA8BqmOLzfZ18b+sEF9owuW5ziCchw6sDtSXoU+CF2QRYGtmDNqZswRw==",
  "applicationName": "ContosoSecurityPortal",
  "options": {
    "authProvider": "cookie",
    "dbProvider": "sqlite"
  },
  "scaffoldTree": "6d54e193f67f60df0459af0cbdb7d0248d46abd4"
}
```

`packageContentHash` is the value `dotnet nuget verify` reports for the package from NuGet.org. `scaffoldTree` is the Git tree ID of the untouched scaffold, which `eng/Compare-TemplateVersions.ps1` reports and `Get-ScaffoldTree` in the [baseline guide](../articles/baseline-branch.md#2-create-the-baseline) returns.

### Sample schema

```json
{
  "$schema": "https://json-schema.org/draft/2020-12/schema",
  "title": "NCAT generation record",
  "type": "object",
  "additionalProperties": false,
  "required": ["schemaVersion", "packageId", "packageVersion", "packageContentHash", "applicationName", "options", "scaffoldTree"],
  "properties": {
    "schemaVersion": { "const": 1 },
    "packageId": { "const": "NetCoreApplicationTemplate" },
    "packageVersion": { "type": "string", "maxLength": 40, "pattern": "^[0-9]+\\.[0-9]+\\.[0-9]+(-[0-9A-Za-z.-]+)?$" },
    "packageContentHash": { "type": "string", "pattern": "^[A-Za-z0-9+/]{86}==$" },
    "applicationName": { "type": "string", "maxLength": 100, "pattern": "^[A-Za-z_][A-Za-z0-9_]*$" },
    "options": {
      "type": "object",
      "additionalProperties": false,
      "required": ["authProvider", "dbProvider"],
      "properties": {
        "authProvider": { "enum": ["cookie", "none"] },
        "dbProvider": { "enum": ["sqlite", "sqlserver", "none"] }
      }
    },
    "scaffoldTree": { "type": "string", "pattern": "^[0-9a-f]{40}$" }
  }
}
```

The option values are those of 2.11.17 and 3.0.0. A release that changes the options needs a new `schemaVersion`. The 40-character tree ID assumes Git's SHA-1 object format. Compare trees in repositories using the same object format.

### Reproduce the scaffold from the record

Save the two samples as `ncat-record.json` and `ncat-record.schema.json` in the ignored `artifacts` directory of an NCAT checkout, then run this from the repository root in PowerShell 7.4 or later. It needs the SDK selected by `global.json` and access to NuGet.org. Delete `artifacts/ncat-record-check` before running it again, because the comparison never overwrites a result.

```powershell
& {
    $ErrorActionPreference = 'Stop'
    $json = Get-Content -Raw artifacts/ncat-record.json
    if (-not (Test-Json -Json $json -SchemaFile artifacts/ncat-record.schema.json)) { throw 'The record is not valid.' }
    $record = $json | ConvertFrom-Json

    ./eng/Compare-TemplateVersions.ps1 -Original $record.packageVersion -Candidate $record.packageVersion `
        -Name $record.applicationName -AuthProvider $record.options.authProvider -DbProvider $record.options.dbProvider `
        -OutputRoot artifacts/ncat-record-check

    $report = Get-Content artifacts/ncat-record-check/report.md
    $fields = @{ packageContentHash = 'NuGet content hash'; scaffoldTree = 'Scaffold tree' }
    foreach ($field in $fields.Keys) {
        $value = "``$($record.$field)``"
        $expected = "| $($fields[$field]) | $value | $value |"
        if ($report -cnotcontains $expected) { throw "The record is stale or wrong: $field does not match both columns." }
    }
    'The record reproduces its scaffold.'
}
```

This proves that the record is consistent with a published package. It does not prove that an application started from that scaffold. For that, compare the scaffold with the application's own history, as in [step 5 of the upgrade guide](../articles/upgrade-generated-application.md#5-prove-the-original-matches).

### Missing or stale records

A record is a claim to check, never a reason to skip the check.

| Situation | What to do |
|:---|:---|
| No record | Take the likely version and name from the commit that introduced the scaffold. Regenerate each of the six option combinations and compare the tree IDs with that commit. An exact match identifies a reproducible combination. Confirm the package version independently from release or installation records, since different packages can generate identical files |
| No record and no exact match | Account for every difference as a local edit, or [stop](../articles/upgrade-generated-application.md#when-to-stop) |
| `scaffoldTree` does not match the regenerated scaffold | Treat the record as wrong. Do not edit the tree ID to make it pass. Establish the inputs as if there were no record |
| Content hash does not match | Stop. The package is not the one that was recorded |
| Record matches its package but not the application | It is probably stale: an upgrade was merged without updating it, or it was updated for an upgrade that was reverted. Check the upgrade history before trusting either version |
| Unknown `schemaVersion` or invalid record | Do not guess the meaning of the fields. Read the inputs by hand and verify them |

Update the record in the same pull request that adopts a new template version, and revert it with that pull request.

## Privacy Review

The record holds only what is needed to regenerate the scaffold.

| Data | In the record? | Reason |
|:---|:---|:---|
| Package ID, version, and content hash | Yes | Public on NuGet.org |
| Provider options | Yes | Reveals the initial authentication and database choice, which the source already shows |
| Scaffold tree ID | Yes | A hash of generated files, taken before any application code exists |
| Application name | Yes | Required input. It can reveal a customer or an unannounced product, so keep the record as private as the source |
| Credentials, connection strings, keys, and tokens | No | Not generation inputs |
| Output directory, home directory, user, and machine name | No | They identify a person or machine and do not affect the output |
| Date and operating system | No | Not needed to regenerate the scaffold |
| .NET SDK version | No | SDK 10.0.405 and 11.0.101 generated the same tree |

The schema rejects unknown fields, and its patterns do not accept paths or connection strings. It cannot recognize a secret that looks like an ordinary identifier, so a person should still review the record before committing it.

An opt-in file would raise a further risk. The template engine offers the [working directory and environment variables](https://github.com/dotnet/templating/blob/main/docs/Binding-and-project-context-evaluation.md#bind-symbols) as values that a template can write into its output, so a later change could add a machine path to every new application.

## Compatibility Assessment

The evaluation used a throwaway prototype of the opt-in file, which is not part of this change. It added a `--generationMetadata` option, off by default, to a local 3.0.0 package. Results are from Linux on 2026-12-24.

| Check | Result |
|:---|:---|
| Record reproduces the upgrade fixture's original scaffold | Same content hash and tree ID |
| Default output with the prototype's option off | Same tree IDs as the unmodified 3.0.0 package for all six option combinations |
| Output with the option on | One added file; nothing else changed |
| The new option used with published 2.11.17 | Generation fails: `'--generationMetadata' is not a valid option` |
| Record with the wrong version, 2.11.15 | Tree ID differs; three files changed |
| Record with the wrong `authProvider` | Tree ID differs; **one** file changed |
| Record with the wrong `dbProvider` | Tree ID differs; one file changed for `none` and 17 for `sqlserver` |
| Tree IDs of the six 2.11.17 option combinations | All different |

The wrong-option results show why the tree ID belongs in the record. A one-file difference is easily mistaken for a local edit.

The prototype could keep default output unchanged, so compatibility is not the reason to decline it. Its costs are ongoing:

- The template engine has no documented value for the package's own version. The release process would have to stamp and check it in one more place.
- The option is itself a generation input. A comparison would also have to know whether the file was requested, which adds the kind of input the record is meant to preserve.
- The option matrix, scaffold manifest, and comparison and upgrade tests would each have to cover it.

This decision affects none of these. Existing applications and packages keep working as they are.

## Consequences

- Default and optional scaffold output stay as they are, and no public option is added.
- Teams with existing 2.x applications can use the record without waiting for a release.
- Nothing prompts a team to create a record. Those who skip it still depend on their first commit, as they do today.
- A hand-written record can be wrong. The check above finds a mismatch but cannot repair it.
- The sample is a format to copy, not a supported contract. NCAT ships no schema file or validator.

## Reconsideration Triggers

Reopen this decision when any of the following occurs:

- the template gains options that make its inputs hard to record or recover by hand;
- `dotnet new` starts recording template identity and inputs itself, or exposes the package version to templates;
- maintainers report upgrades that stopped because nobody had recorded the inputs, despite the documented practice; or
- NCAT adopts a tool that must read the inputs without a person.

These follow-ups each need a separate decision, and this record authorizes none of them: publishing the schema as a supported file, adding a record parameter to `eng/Compare-TemplateVersions.ps1`, or adding a template option.

## Alternatives Considered

- **Adopt the opt-in file.** Not selected because it cannot verify itself, does not help existing applications, and adds an option to maintain.
- **Defer the opt-in file.** Not selected because no pending work would change the result. The triggers above say what would.
- **Always write the file.** Not selected because it changes default output for every consumer.
- **Put the inputs in an MSBuild property or assembly attribute.** Not selected because it has the same limits as the file and could also disclose the template version in deployed binaries.
- **Keep only the current free-form advice.** Workable, and still acceptable for a single maintainer. The structured record adds a tree ID to check regenerated output against the recorded scaffold.

## Related References

- [Issue #811](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/811)
- [Consumer maintenance plan](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/release/3.0.0/ROADMAP.md#consumer-maintenance-plan-for-release300)
- [Upgrade a Generated Application](../articles/upgrade-generated-application.md)
- [Keep a Template Baseline](../articles/baseline-branch.md)
- [Compare two template versions](../articles/template-packaging.md#compare-two-template-versions)
- [Test an upgrade with local customizations](../articles/template-packaging.md#test-an-upgrade-with-local-customizations)
