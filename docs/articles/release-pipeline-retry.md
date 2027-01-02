# Stable Release Pipeline and Retry Behavior

Stable `v*.*.*` releases use one ordered publication pipeline. The tag triggers `Publish Stable Release`; container
preflight must pass before the reusable template-package workflow can complete its evidence boundary and NuGet
publication, and the retained container is published afterward.

## Ordered publication sequence

The production path is:

1. Build and export the exact container candidate.
2. Scan that archive, generate its SPDX and SARIF evidence, and enforce the HIGH/CRITICAL threshold.
3. Retain the scanned image and container evidence for 30 days as workflow artifacts.
4. Build and validate the template package.
5. Generate the package SPDX SBOM and package manifest.
6. Install that exact package in a clean environment and restore, build and test all six scaffold combinations, in a job without publication permissions.
7. Attest the package and package evidence when the run is tag-based.
8. Sign the exact package with Cosign keyless signing and verify the bundle against the exact signer identity, including tamper and untrusted-identity cases.
9. Create or resolve the GitHub Release.
10. Upload the package, its Sigstore bundle, and the package evidence to the GitHub Release.
11. Verify that those assets are present and anonymously retrievable, and verify the anonymously downloaded package against its bundle.
12. Push the package to the configured NuGet source.
13. Download the NuGet.org-served package, verify its repository signature, and repeat the clean six-combination check in another job without publication permissions.
14. Load and publish the retained container image without rebuilding it, then resolve its immutable digest.
15. Sign the image digest, publish container provenance, and verify both against the exact signer identity.
16. Download the already-published package, bundle, and package evidence without polling, and verify the package signature and provenance again.
17. Generate and upload the unified release-evidence manifest.
18. Verify the complete GitHub Release evidence set.

The `template-package-publish` environment remains attached to the publish job for NuGet Trusted Publishing identity,
but it has no required-reviewer rule or wait timer. Explicit `needs:` dependencies enforce preflight, package, and
container ordering without approval waits or the former mutual 30-minute polling dependency.

## Evidence-first NuGet boundary

NuGet publication is intentionally placed after all retryable package preparation and release-evidence checks. A tagged run cannot reach `dotnet nuget push` until the package SBOM and manifest have been uploaded to the GitHub Release and `Assert-GitHubReleaseAssets.ps1` has verified that those assets are anonymously retrievable.

The NuGet push retains `--skip-duplicate` so rerunning the same release is safe when the provider reports that the exact package version already exists. A published stable package version is never overwritten.

## Failure and retry matrix

| Failure point | Public state | Retry guidance |
| --- | --- | --- |
| Package build, validation, SBOM generation, or provenance attestation | No NuGet publication | Correct the failure and rerun. No registry cleanup is required. |
| Package signing or Sigstore bundle verification | No NuGet publication | Correct the failure and rerun the same tag workflow. A rerun signs the same package again and replaces the bundle. A run not started by the tag push fails the trigger check by design. |
| GitHub Release creation, package-evidence upload, or anonymous evidence verification | No NuGet publication | Correct the release/evidence problem and rerun. Evidence upload uses `--clobber`. |
| Clean-consumer check of the exact release package | No NuGet publication | For a transient restore or network failure, rerun the same tag workflow. For a package defect, correct it in a new version; do not bypass the check. |
| NuGet push | Package may or may not exist | Check the package source, then rerun the same tag workflow. `--skip-duplicate` makes an already-published version non-fatal. |
| Signature or clean-consumer check of the NuGet.org-served package | NuGet is public; no image is published | Rerun if NuGet.org was slow or the failure was transient. Otherwise follow the [post-publication recovery steps](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/RELEASE.md#post-publication-failure-and-recovery). |
| Container build or vulnerability threshold during preflight | Nothing is published | Correct the container failure and rerun the same tag workflow. The package job cannot start until preflight passes. |
| GHCR push, signing, container provenance, or image signature verification | NuGet is public; image may be partially published | Inspect the version digest and tags. Rerun only when the same release commit and intended image are being published; otherwise use a corrective patch release. |
| Unified evidence generation, upload, or final verification | NuGet and container are public | Rerun immediately to restore the durable evidence boundary. Evidence upload uses `--clobber`; do not change already-published artifact identity. |

## Missing evidence behavior

The container stage no longer waits for package evidence. Once the package job has succeeded, the expected package SBOM and manifest must already be present on the GitHub Release. If either asset is missing, download or verification fails immediately and the release run stops.

This fail-fast behavior is intentional: ordering is represented by workflow dependencies rather than by timing assumptions or maintainer approval timing.

## Production entry point

For a production stable release, create the `vMAJOR.MINOR.PATCH` tag only after the release commit is merged into protected `main`. Do not use the reusable container workflow as an independent production release entry point. Manual template-package runs are always pack-only and cannot publish a package.
