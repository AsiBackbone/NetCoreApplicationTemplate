# 3.0.0 Release Readiness Record

This record maps the .NET 11 review and issue #748 acceptance gates to the
implemented evidence. It distinguishes candidate evidence from facts that can
exist only after a maintainer authorizes and publishes the stable release.

## Release decision boundary

The prepared version is `3.0.0`, but this document is not release authority.
Do not create or move a stable tag, publish to NuGet.org, publish a container,
merge into `main`, replace 2.x support markers or describe 3.0.0 as the current
stable release until the maintainer records the decision and the protected
workflow succeeds.

The independently serviceable `main` and latest 2.x package remain the recovery
baseline. Existing generated applications are unchanged because template
installation never rewrites generated source.

## Review disposition

| Review area | Disposition | Evidence |
|:---|:---|:---|
| #739 SDK, dependency and scaffold baseline | Fixed | SDK 11.0.101 (originally validated on 11.0.100), `net11.0`, C# 15, central dependency/build authority, locked restore and six-option scaffold baseline. |
| #740 CSRF, token handling and external authentication | Fixed | Global antiforgery retained; OAuth/OIDC/SAML success and rejection boundaries, OIDC freshness, `SaveTokens=false` and ordinal external-login identity are tested and documented. |
| #741 configuration precedence and generated security posture | Fixed | Chained/environment empty-value behavior, all six generated authorization postures and non-Development host/proxy/Data Protection/OIDC rules are tested. |
| #742 EF Core/provider and audit contract | Fixed | SQL Server compatibility level 150, provider-specific migration boundaries, SQLite/SQL Server validation and unchanged audit-completion v1 vectors. |
| #743 outbox, reconciliation, host and DI failure | Fixed | Transient/terminal worker behavior, rollback, replay, ambiguity, cancellation, stop timeout and disposal aggregation have regression coverage. |
| #744 predicted OpenAPI incompatibility | Not applicable to the original baseline | The original dependency graph had no OpenAPI package or endpoint; restore and API-versioning behavior were verified before adding a feature. |
| #779 deliberate native OpenAPI enhancement | Fixed | Native OpenAPI is configuration-driven, Development-on/non-Development-off, version-aware, contract-tested and adds no interactive UI dependency. |
| #745 HTTP, telemetry and runtime edge cases | Fixed or demonstrated non-applicable | Serialized OTLP and real Kestrel tests cover applicable behavior. Legacy ConcurrencyLimiter and application DateOnly/TimeOnly parsing findings were not present. |
| #747 container, CPU and test runner | Fixed for candidate implementation; publication evidence transferred | Digest-pinned x64/ARM64 execution, non-root posture, mounts, liveness, DAST and Microsoft.Testing.Platform behavior passed. Exact published image evidence remains a release-workflow gate. |
| #746 installation, package trust and release evidence | Pre-publication implementation fixed; post-publication blocked by sequencing | Exact candidate installation, all-six matrix and positive/negative signature policy passed. The publish workflow tests the exact GitHub Release package before the NuGet push. GitHub Release and NuGet.org-served package verification require publication. |

No review finding is silently omitted. Publication-dependent work remains open
instead of being classified as fixed on candidate-only evidence.

## Candidate validation evidence

Hosted CI run
[47236622417](https://github.com/AsiBackbone/NetCoreApplicationTemplate/actions/runs/47236622417)
passed at commit `960848b53d9ce524c7a7ff585483121b6d0b9fad` with `smoke_all=true`:

- build validation and all repository tests passed;
- all six package-generated option combinations passed exact-version clean
  installation, locked restore, Release build and Microsoft.Testing.Platform
  testing;
- native Linux x64 and ARM64 plus Windows and macOS smoke jobs passed;
- both OWASP ZAP jobs reported zero Low, Medium or High alerts;
- signature-policy positive and negative cases passed;
- coverage was 99.02% line and 90.39% branch; and
- repeatability covered 6/6 assemblies, 4/4 lock files and 315/315 normalized
  package entries.

The enforced repository line floor is 75%. Security-critical files default to
75% line and 60% branch floors, with any stricter per-file values retained.
These are the current enforced values, not review estimates.

Local stable-candidate validation on 2026-12-04 used SDK 11.0.100 and the
centrally resolved `3.0.0` package identity:

- solution locked restore and zero-error/zero-warning Release build passed;
- all 770 repository tests passed;
- filtered coverage was 98.99% line and 90.39% branch, and every
  security-critical per-file floor passed;
- the exact `NetCoreApplicationTemplate.3.0.0.nupkg` passed manifest and
  version-consistency validation; and
- clean isolated installation plus manifest, option, lock-file, restore, build
  and Microsoft.Testing.Platform tests passed for all six authentication and
  database combinations.

The NCAT and AsiBackbone adapter copies of the audit-completion v1 fixture are
byte-identical at SHA-256
`8421CEC20271CE88B132DE7C95B73877D9E14E3D20B93F45C4922EECD0A4898E`.

### Evidence for the current pins

The evidence above predates SDK 11.0.101, runtime 11.0.1, the refreshed
container digests and later template changes, so it does not cover the current
candidate. Hosted CI run
[51871032197](https://github.com/AsiBackbone/NetCoreApplicationTemplate/actions/runs/51871032197)
passed on 2026-12-26 at commit `a372792` with those pins. It covered the build,
repository tests, repeatability, Linux x64 and Windows smoke jobs, all six option
combinations, the clean package consumer, and the 2.x upgrade test.

Its signature-policy job also passed, but that version of the negative checks
could accept an unrelated installation failure. The checks now require the
specific NuGet diagnostic for each case.

That run did not include macOS or native ARM64. The maintainer decided on
2026-12-30 not to require a full-platform run for 3.0.0, because GitHub-hosted
macOS capacity is limited. macOS runs once, on the release tag, before NuGet
publication. Native ARM64 last passed on 2026-12-04 with the earlier SDK and
container digests, so ARM64 on the current pins is untested.

Hosted CI run
[53217795604](https://github.com/AsiBackbone/NetCoreApplicationTemplate/actions/runs/53217795604)
passed on 2027-01-01 at commit `22a3df7`, after the final Dependabot merge:

- all 804 repository tests passed, with 99.01% line coverage and every
  security-critical floor met;
- the clean package consumer, including the stricter signature-policy checks, and
  all six option combinations passed;
- repeatability matched 6/6 assemblies and 322/322 normalized package entries; and
- the Linux x64 OWASP ZAP gate passed with no active Low, Medium or High alert.
  One High path-traversal alert on the login `ReturnUrl` is a reviewed false
  positive, suppressed in `.zap/alert-suppressions.json`.

Dependabot updates only `main`, so that commit still pinned the older .NET 11
container images. On 2027-01-01 the pins moved to Microsoft's 2026-12-21 rebuilds
of the same versions. Ubuntu's advisory data lists two HIGH vulnerabilities in the
earlier runtime image, CVE-2026-136270 (glibc) and CVE-2026-150246 (shadow), and
none in the rebuild. The release preflight's Trivy scan remains the authoritative
gate and blocks publication on any HIGH or CRITICAL finding.

Before release authorization, confirm CI passed for the exact stable candidate
commit that contains the new container pins, and link that run in issue #748.
Local success is necessary but does not replace the protected hosted gates.

## Contract and version consistency

- `Directory.Packages.props` is the sole project dependency-version authority.
- `Directory.Build.props` is the sole shared framework, language, version,
  restore, analyzer and build-parameter authority.
- Repository lint rejects a project-local package version or duplicate shared
  build property.
- Audit-completion v1 vectors retain their committed bytes and are exercised by
  property tests and provider validation. The AsiBackbone adapter consumes the
  same v1 contract; any intentional incompatible change requires a new contract
  version rather than rewritten vectors.
- `3.0.0` is aligned across package/assembly/file identity, package README,
  changelog, release notes, citation metadata and Zenodo metadata. README and
  support-policy current-release markers remain at the published 2.x release until the
  post-release synchronization workflow observes a successful stable release.

## Container and deployment assurance

The SDK and runtime image digests changed after the 2026-12-04 validation and again on 2027-01-01. If
either pin changes again, rerun native x64 smoke, runtime isolation, liveness,
DAST and scanning before authorization. Operators deploying to ARM64 must
validate their own image on that platform.

Production approval must separately review exact proxy and host trust,
read-only root filesystem policy and required writable mounts, deployed CPU/OS
support and readiness semantics. Development Compose demonstrates the intended
shape but is not a certification of an operator's production environment.

## Gates that remain open until publication

After the maintainer decision and protected stable publication:

1. Verify the exact GitHub Release package manifest, hashes, Sigstore bundle and
   provenance, and confirm the clean six-option consumer check of that package
   passed before the NuGet push.
2. Separately download the repository-signed NuGet.org bytes, run
   `dotnet nuget verify --all`, install exact ID/version in a clean environment,
   and restore/build/test all six generated applications.
3. Verify the release image Trivy result, SPDX SBOM, OCI signature, provenance,
   digest and intended registry manifest platforms.
4. Confirm all durable GitHub Release assets, release notes, Docs/DocFX,
   CITATION/Zenodo metadata and the published five-minute onboarding path.
5. If any gate fails, preserve immutable evidence, stop promotion and follow
   the incident/recovery procedure in `RELEASE.md`.

Only after that evidence is linked should #746 and the final publication
criteria in #748 be checked and the tracker closed.
