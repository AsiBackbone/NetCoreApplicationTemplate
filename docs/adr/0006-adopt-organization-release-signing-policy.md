# ADR-0006: Adopt the organization release-signing policy for the template package

## Status

Accepted on 2026-12-04. Supersedes [ADR-0005](0005-defer-nuget-package-signing.md).

Decision owner: [@cdcavell](https://github.com/cdcavell), repository and package publishing owner. The organization-level decision is owned by the AsiBackbone organization maintainers and recorded in the [release artifact signing and supply-chain trust policy](https://github.com/AsiBackbone/.github/blob/main/assurance/SIGSTORE.md) ([AsiBackbone/.github#83](https://github.com/AsiBackbone/.github/issues/83)).

This decision has no mandatory review date. Reconsider it when a [reconsideration trigger](#reconsideration-triggers) occurs, and otherwise through the ordinary review of the organization policy.

## Context

ADR-0005 deferred NuGet author signing for the `NetCoreApplicationTemplate` package and required a review no later than 2027-03-31 or before the first 3.0.0 release candidate. The deferral reflected custody constraints that still hold: the repository and package are solo-maintained, and there is no project-controlled code-signing certificate service with shared custody, timestamping, NuGet.org registration, rotation, revocation, incident response, and recovery ownership independent of one workstation.

On 2026-12-04 the organization adopted a layered release-signing architecture for all AsiBackbone repositories. Under it, native NuGet author signing with a project-controlled certificate is **not required**, subject to reconsideration triggers, and each distribution channel must instead carry its own verifiable evidence.

NCAT already publishes every control that policy requires for its channels:

- NuGet Trusted Publishing authenticates the protected `template-package-publish` workflow to NuGet.org.
- NuGet.org repository-signs the package it serves.
- For releases after `v2.11.9`, a Cosign keyless blob signature covers the exact `.nupkg` attached to the GitHub Release, bound to the `publish-template-package.yml` release-tag identity and verified before NuGet publication ([#698](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/698)).
- A Cosign keyless signature covers the published OCI image digest.
- GitHub build-provenance attestations, SPDX SBOMs, and SHA-256 manifests are attached to every tagged release.

## Decision

Adopt the organization release-signing policy for the template package and the OCI image. Native NuGet author signing is **not required** for NCAT. ADR-0005's deferral is replaced by this closed decision, and its mandatory review is discharged. A release line that carries a renewed ADR-0005 deferral (the `release/3.0.0` line records one dated 2026-12-03) discharges that renewal when it integrates this ADR.

Each distribution channel keeps its own evidence and verification:

| Channel | Required evidence | Verification |
| --- | --- | --- |
| NuGet.org package | NuGet.org repository signature; publication through NuGet Trusted Publishing | After each publication, download the package from NuGet.org and run `dotnet nuget verify --all <package-path>`, recording the SDK version, platform, and result for that release. Ordinary consumers need nothing beyond the .NET SDK. |
| GitHub Release package | Cosign keyless blob signature bundle (`*.sigstore.json`) | `cosign verify-blob` against the pinned `publish-template-package.yml` release-tag identity, before NuGet publication and again after upload, with negative tests. |
| OCI image | Cosign keyless signature over the immutable digest | `cosign verify` against the pinned `publish-container.yml` release-tag identity, by `@sha256:<digest>` only. |
| Build provenance | GitHub artifact attestations for the package, its evidence, and the image | `gh attestation verify` for the downloaded subject. |
| Inventory and integrity | SPDX SBOMs and SHA-256 manifests | Hash comparison against `release-evidence-manifest.json` and the component manifests. |

Keep these controls distinct in release notes, documentation, and evidence:

- **Publishing authentication:** Trusted Publishing authorizes the workflow to publish. It places no signature in the package.
- **Repository signature:** NuGet.org's signature on the bytes it serves. It identifies the registry, not NCAT, and it changes the package bytes.
- **Detached Sigstore signature:** covers only the GitHub Release `.nupkg`. It cannot verify the repository-signed NuGet.org copy, and NuGet tooling does not evaluate it during install.
- **OCI signature:** covers only the image digest.
- **Provenance:** build evidence binding a subject digest to the workflow, ref, and commit. It is not a signature over the package for NuGet clients.
- **Author signature:** not produced. A consumer requirement for a project-controlled author certificate is consumer-specific and is not satisfied by any control above.

This decision changes no package, API, template option, signer identity, or algorithm. It does not close or weaken any existing release gate, including the 3.0.0 gates in [#746](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/746) and [#748](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/748).

## Consequences

Release reviews confirm that no reconsideration trigger has occurred instead of re-checking a deferral date. No certificate custody, renewal, or revocation obligation is taken on.

The following residual risks are accepted. The layered controls do not provide guarantees equivalent to a project-controlled NuGet author signature:

- A consumer whose NuGet `trustedSigners` policy, `signatureValidationMode` configuration, contract, or regulator requires an NCAT author certificate cannot consume the package as compliant.
- The registry package is trusted through NuGet.org. Its repository signature does not bind the package to NCAT's release workflow, so NuGet.org account security and the Trusted Publishing configuration remain part of the trust chain for registry consumers.
- Repository signing changes the package bytes, so the GitHub Release Sigstore bundle cannot verify the NuGet.org copy. A consumer who wants workflow-identity verification must use the GitHub Release package.
- Keyless verification depends on Sigstore trust services and GitHub Actions OIDC; offline consumers need a separately distributed trusted root.
- Signatures, provenance, and SBOMs are origin and inventory evidence, not proof that the package or generated application is free of vulnerabilities.

Historical release evidence and release notes are not rewritten. Manifests generated before this decision record that NuGet author signing was deferred under ADR-0005; those statements remain accurate for the releases they describe.

## Reconsideration Triggers

Record a new decision through a reviewed pull request, not an issue comment, when any of the following occurs:

- a consumer, registry, or contract requires NCAT author-signed packages and cannot use the verification paths above;
- NuGet, NuGet.org, Sigstore, GitHub, or the .NET SDK change how template packages are signed, verified, or trusted, including template-installation signature policy;
- maintainership or package ownership expands, or publication becomes fully automated;
- a practical project-controlled certificate service becomes available;
- a supply-chain incident, compromise of a publishing account or trust service, or a credible threat-model change makes the residual risks unacceptable; or
- the organization policy changes its NuGet author-signing decision.

Adopting author signing requires a replacement ADR that identifies the certificate owner and storage boundary, timestamp authority, NuGet.org registration, workflow integration, rotation schedule, revocation and incident response, verification commands, and recovery ownership.

## Alternatives Considered

- Renew the ADR-0005 deferral with a new review date. Rejected because a deferral implies a pending implementation that the organization has decided not to require.
- Adopt NuGet author signing now. Rejected because the custody, continuity, and recovery controls are not established, and no consumer or registry requirement calls for it.
- Treat the Sigstore bundle, Trusted Publishing, or provenance as package signing. Rejected because none of them is a NuGet author signature, and describing them that way would overstate the guarantee.

## Related References

- [Release artifact signing and supply-chain trust policy](https://github.com/AsiBackbone/.github/blob/main/assurance/SIGSTORE.md)
- [AsiBackbone/.github#83](https://github.com/AsiBackbone/.github/issues/83)
- [Issue #780](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/780)
- [ADR-0005: Defer NuGet package signing with a mandatory review date](0005-defer-nuget-package-signing.md)
- [Issue #698](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/698)
- [Container Release Publishing](../articles/container-publish.md#release-signatures)
- [Security Policy](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/SECURITY.md)
- [Release Checklist and Runbook](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/RELEASE.md)
