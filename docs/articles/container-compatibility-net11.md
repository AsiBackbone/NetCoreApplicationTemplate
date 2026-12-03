# .NET 11 Container and CPU Deployment Preflight

This checklist accompanies [the 2.x-to-3.0 migration guide](v2-to-v3-migration.md) and issue #747. It distinguishes **source configuration**, **CI checks**, and **operator evidence**; it is not a claim that every target machine or release artifact has already been tested.

## Platform and hardware gate

The repository pins SDK `11.0.100` in `global.json`, an SDK image `mcr.microsoft.com/dotnet/sdk:11.0.100` and an ASP.NET runtime image `mcr.microsoft.com/dotnet/aspnet:11.0`. `Dockerfile` uses immutable `@sha256` references for both images. A digest identifies an immutable manifest/index; it does **not** prove all target machines can execute it or that the latest patched image is selected.

- Record target OS, container runtime, host/VM CPU model, `docker info --format '{{.Architecture}}'`, and `docker buildx imagetools inspect` output for both pinned digests. Confirm the image index has the intended Linux architecture, e.g. `linux/amd64` or `linux/arm64`, before scheduling the workload.
- For x86/x64 Linux, Windows or macOS hosts, .NET 11 updates its minimum CPU instruction baseline to **x86-64-v2**. Older x86/x64 CPUs and VM configurations masking the required instruction sets are unsupported. Check the actual execution host/VM, not only the build agent. Linux x86-64-v2 detection can be assisted by `ld-linux-x86-64.so.2 --help` on a compatible glibc host; confirm the runtime starts rather than relying only on flag inspection.
- ARM64 has its **own** .NET 11 architecture-specific minimum instruction requirements. Check the Microsoft runtime compatibility note and target ARM64 platform documentation; **do not** require x86-64-v2 or x86 CPU flags on ARM64.
- The repository Dockerfile builds **Linux** images. Windows container support and cross-architecture runtime behavior are **not** certified by the existing Linux smoke test. An operator must test every production OS/architecture combination intended for support.

Microsoft references: [minimum hardware change](https://learn.microsoft.com/en-us/dotnet/core/compatibility/jit/11/minimum-hardware-requirements), [.NET 11 runtime](https://learn.microsoft.com/en-us/dotnet/core/whats-new/dotnet-11/runtime), [.NET 11 compatibility list](https://learn.microsoft.com/en-us/dotnet/core/compatibility/11).

## Local scaffold and container smoke checks

Run from the repository root with a Docker engine and .NET 11 SDK available:

```powershell
dotnet --info
docker build --pull -t projecttemplate-web:dev .
docker compose config
docker compose -p ncat747 up --build -d
try {
    ./scripts/Assert-ComposeRuntimePosture.ps1 -ProjectName ncat747
    Invoke-WebRequest http://127.0.0.1:8080/health/live -UseBasicParsing
    Invoke-WebRequest http://127.0.0.1:8080/health/ready -UseBasicParsing
    docker compose -p ncat747 ps
    docker compose -p ncat747 logs --no-color
}
finally {
    docker compose -p ncat747 down --volumes --remove-orphans
}
```

Check endpoint responses and logs for startup, storage permission, and readiness failures. `/health/ready` does not verify the database unless a dependency-aware readiness check has been registered. The CI **packaged-scaffold** smoke test separately builds the generated Dockerfile/Compose, invokes `Assert-ComposeRuntimePosture.ps1`, and checks `/health/live` on Linux; CI evidence must be reviewed, not inferred from this document.

For the currently committed Compose configuration, verify:

| Boundary | Expected evidence |
| --- | --- |
| Runtime identity | Non-root `APP_UID` in image / running container |
| Network | `127.0.0.1:8080:8080` development host binding; no public exposure by default |
| Privileges | `no-new-privileges:true` and `cap_drop: [ALL]` in Compose |
| Database, keys, logs | Separate named writable volumes at `/app/data`, `/app/data-protection-keys`, `/app/Logs` |
| Proxy trust | Development-only `ClearKnownNetworksAndProxies=true`; explicitly configured trusted networks/proxies and allowed hosts required for production |
| Health | `/health/live` checks process responsiveness; configured readiness checks determine `/health/ready` semantics |

The runtime image's Dockerfile currently creates three writable directories in `/app` and sets the user before startup. The example Compose configuration does **not** enable `read_only: true`. To deploy with a read-only root filesystem, validate with the production deployment spec (e.g., Kubernetes `readOnlyRootFilesystem: true` or Compose `read_only: true`), retain writable mounts only for required data/key/log paths and any verified temporary-file needs, and exercise login/cookie issuance, database writes, restart continuity, and application shutdown. Do not blindly enable read-only mode without validating write paths.

## Test runner and writable artifacts

`global.json` sets `test.runner` to `Microsoft.Testing.Platform`. The repository coverage script `scripts/Invoke-MtpCoverage.ps1` explicitly routes MTP results under `artifacts/test-results/<project>` and CI uploads that path. No VSTest-specific compatibility workaround is required for **this configured runner**. A consumer selecting VSTest inside a restricted/read-only test container must explicitly create/mount a writable **test artifact base directory**, in accordance with [.NET 11's VSTest container change](https://learn.microsoft.com/en-us/dotnet/core/compatibility/containers/11/vstest-artifacts-base-directory). Never relax production root filesystem permissions to satisfy tests.

## Release evidence and remaining conditional work

For a release candidate, record the actual tested commit, `global.json` SDK version, both base image digests, Docker platform(s), CI run URL, probe results, and host architecture/CPU checks. The baseline SDK/digest update belongs to the coordinated .NET 11 upgrade task; any digest replacement requires fresh build, scan and smoke-test evidence.

Review the tag-driven [container release workflow](container-publish.md) for Trivy Critical/High vulnerability gate, SBOM, OCI digest signature, provenance and their recorded verification commands. These are **release-time** controls: an untagged branch build cannot be described as a signed/scanned published image. Verify the exact digest actually being deployed, not a mutable `latest` tag. An image scan and signature check does not establish CPU compatibility or eliminate the need for runtime preflight.

**Conditional findings:** The VSTest writable-base-directory change is not applicable to the configured MTP repository test runs; x86-64-v2 is not an ARM64 requirement; a read-only production root filesystem is not implemented by development Compose; Windows-container and ARM64 CI smoke coverage are not established by the Linux runner. Record each separately rather than marking it as tested.
