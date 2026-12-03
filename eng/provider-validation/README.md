# EF Core 11 provider release validation — #742

Target: `release/3.0.0`, following Phase 1 commit `2da7f051`. This is maintainer-only release evidence, not an application startup or schema-management feature. No published audit vector or package version is modified.

## Run

From the repository root, using PowerShell 7 and the SDK selected by `global.json`:

```powershell
pwsh -NoProfile -File ./eng/Test-EfCore11ProviderCompatibility.ps1
```

This validates the actual locked graph, executes the repository test suite (including the published v1 vectors and FsCheck tests with vector regeneration disabled), packs the template, and runs all six installed-package combinations. The validator copies a test-only probe into each disposable generated test project after the normal scaffold checks. It is not included in the package. The isolated template hive avoids replacing an ordinarily installed NCAT template. The dependency graph, migration/query inventories and final summary are kept under `artifacts/efcore11-provider-validation/`. Generated projects, the package and isolated template hive are retained in a short disposable workspace beneath the system temporary directory, recorded in `workspace.txt`. On Windows, if intermediate paths are still too long, pass an existing short directory (for example, `-WorkspaceRoot C:\Temp`) to the runner. The generated project name is `ContosoSecurityPortal`, matching the approved scaffold manifest. Existing validation scripts run in separate PowerShell processes and any nonzero exit stops the run. Remove the recorded workspace after reviewing the evidence. No successful summary is written on a failing run. Review console/test output before sharing it; database errors may contain local server or database details.

### Live SQL Server validation (required for release approval)

Use a **dedicated, pre-created, empty, disposable database** on a non-production SQL Server 2019 (major 15) or newer instance. Set database compatibility to 150 as the administrator before running the validator. Use a trusted TLS certificate, an explicit database name beginning with `NCAT742_`, and a test principal with schema creation and database `VIEW DEFINITION` permissions. Never use an existing application database. The probe checks database identity, engine major version, actual compatibility level, metadata visibility and absence of user tables before it performs migration calls. It does not create/drop the SQL Server database or change compatibility settings. After the run, the maintainer owns disposal of the database; create a fresh empty one before repeating the test. A newer server at compatibility 150 is useful evidence, but it does not substitute for testing the SQL Server 2019 engine itself.

Supply `NCAT742_SQLSERVER_CONNECTION_STRING` securely as a process environment variable (for example, integrated authentication against the disposable database). The validator never passes it as an argument to the EF CLI or writes it to configuration. Use `Encrypt=True;TrustServerCertificate=False` (or strict encryption with certificate validation); do not relax certificate validation for this release test. Then run:

```powershell
pwsh -NoProfile -File ./eng/Test-EfCore11ProviderCompatibility.ps1 -IncludeLiveSqlServer
Remove-Item Env:NCAT742_SQLSERVER_CONNECTION_STRING -ErrorAction SilentlyContinue
```

The SQL Server cookie scaffold first proves EF Core 11 rejects a migration request with an empty migration assembly and creates no user tables. The exact centrally selected EF CLI version is then installed into an isolated tool directory and used to generate `InitialSqlServer` in that scaffold only. The same disposable database receives the provider-specific migration, verifies applied history, reapplies to an already-current schema, executes actual queries, and materializes data. Both SQL Server auth options still run the generated application test suites; only one needs the live schema exercise because the migration model is independent of the web authentication posture. The generated SQL Server migration is an evidence artifact, not a file to copy into NCAT's SQLite migration history.

## Evidence and acceptance criteria

| Criterion | Evidence / decision |
|---|---|
| SQL Server compatibility | Phase 1 selects 150. Live probe checks engine and database compatibility, actual CASE translation/execution, Math.Min/Max final-projection execution and absence of GREATEST/LEAST in the SQL. Math.Min/Max final projections can be client-evaluated; the CASE query separately demonstrates SQL execution. SQL Server 2022-only function translation is not promised at 150. |
| Migration ownership | `migration-inventory.txt` records tracked migration calls, CLI references, and warning configuration. The SQLite test explicitly exercises an empty migration assembly and the shipped history; SQL Server exercises empty and newly generated provider-specific history. No auto-migration or warning suppression is introduced. Review inventory for any production call, including `IMigrator` aliases, and confirm its intended lifecycle. |
| Split-query concurrency | `query-inventory.txt` captures split-query configuration and include calls. Explicit production split-query matches cause validation to fail pending a targeted test. A maintainer must review the inventory for indirect/custom query configuration before declaring this criterion not applicable. EF Core 11 can throw `DbQueryConcurrencyException` during read materialization; it is not a `DbUpdateConcurrencyException` from optimistic write concurrency. Where a consuming application opts into split queries, retry the entire read with a fresh context and bounded attempts, or choose a suitable serializable/snapshot transaction or a single query. This script does not add a synthetic split-query reproduction when NCAT does not use that feature. |
| SqlClient authentication | The release branch lock files resolve EF Core 11.0.0 and Microsoft.Data.SqlClient 7.1.1. The infrastructure/test graph pins Pkcs 11.0.0 (the web lock graph does not list it). The Azure extension is absent, and the package source maps exclusively to nuget.org. The validator checks these decisions against the current locked graph. The default integrated authentication and ordinary SQL authentication do not need `Microsoft.Data.SqlClient.Extensions.Azure`. A consumer opting into driver-provided `Active Directory ...` authentication must add the matching Azure extension, update its central version/source mapping/locks, and test that authentication mode; this is not a baseline feature. Preserve TLS and certificate validation. |
| Audit contract | Existing v1 vector and property tests execute in the repository suite with a fixture SHA-256 guard. Provider probes verify actual binary identity-key materialization, millisecond timestamps, default omission/masking, re-verification of the committed receipt, synthetic persisted JSON collection ordering/numeric lexemes/binary representation, and failure when collection order changes. A live SQL Server scalar decimal cast also checks rounding/materialization. No production decimal entity or primitive collection is invented just for this test. |
| Database-free scaffold | Both `none` options exercise the actual generated host and absence of DB-backed services/readiness registration, plus infrastructure registration without a connection string and the live health endpoint. All six combinations are restored, built and tested from the package. `none` intentionally keeps reusable EF source and packages; it does not require a database at runtime. |

Review the actual test results and inventories before checking the issue's top-level criteria. `ScaffoldValidationPassed_LiveSqlServerNotRun` is only partial evidence. `ValidationPassed` means the requested executable checks passed, not that the inventory review or all supported engine versions have been independently approved.

## Upstream references

- [EF Core 11 breaking changes](https://learn.microsoft.com/en-us/ef/core/what-is-new/ef-core-11.0/breaking-changes)
- [SQL Server provider compatibility](https://learn.microsoft.com/en-us/ef/core/providers/sql-server/)
- [SqlClient release notes](https://learn.microsoft.com/en-us/sql/connect/ado-net/microsoft-data-sql-client-release-notes)
