# Automated SQL Server 2019 release assurance (#742)

The workflow `provider-integration-validation.yml` runs the existing
Phase 2 validator on a GitHub-hosted Ubuntu runner with an isolated SQL Server
2019 Developer Edition container. No local database, repository secret or
persistent database is needed.

## Trigger and review

The workflow runs when provider-related paths change in a pull request to `main`
or `release/3.0.0`, or in a push to either branch. The workflow file lists the
paths. It can also be started manually from either branch. The job is skipped for
a manual run on any other branch. It is not a required check for merging to `main`.

Harden-Runner blocks outbound connections that are not on the workflow's
allow-list. If a legitimate endpoint is blocked, follow the
[runner egress policy](../../docs/articles/build-quality.md#runner-egress-policy).

Open the Actions run named **EF Core 11 provider integration validation** and
review the job output and the `sqlserver2019-provider-validation-*` artifact.
A successful job requires the six packaged scaffold combinations, real SQL
Server migration and materialization tests, unchanged contract vectors, and a
live validation summary for the checked-out commit. Review the source inventories
and all original issue criteria separately before approving the release.

## Isolation and TLS

The provisioner pulls the official maintained `2019-latest` image, resolves its
immutable digest, and runs that digest. The digest is retained with the actual
engine build and compatibility level. The tag can change between runs; this is
current-maintenance-image assurance, not a fixed-CU reproducibility guarantee.
The engine major version must be exactly 15. The database compatibility level
must be 150. The listener binds only to a randomly allocated loopback port.

The script creates a short-lived CA and localhost certificate, installs only
the public CA in the disposable host and container trust stores, and requires
encryption with certificate validation for both bootstrap and application probes.
It does not pass `-C` to sqlcmd or enable `TrustServerCertificate` in SqlClient.
The generated administrator password is only used for provisioning. The live
probe uses a separately generated database-scoped principal with `db_owner`
rights in the disposable database, not server administrator rights. This is not
an example production database authorization posture.

No passwords, private keys, generated configuration, raw container logs, or
build directories are uploaded. Only selected evidence and generated migration
source are retained for seven days. The workflow log contains the validator's
normal test output; review logs before sharing externally. Run-local passwords
and the connection string are masked. Cleanup removes the container and its
anonymous volumes, the host CA and temporary workspace on normal exit or error;
GitHub-hosted runner disposal provides the final boundary on forced termination.
Do not run this provisioner on self-hosted or shared development machines.

The first Actions run must establish that the selected image, runner, TLS
configuration, EF CLI and tests actually work together. Neither a static workflow
check nor an earlier non-live validation run establishes live compatibility.
