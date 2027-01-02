# ADR-0005: Defer NuGet package signing with a mandatory review date

## Status

Superseded by [ADR-0006: Adopt the organization release-signing policy for the template package](0006-adopt-organization-release-signing-policy.md) on 2026-12-04. ADR-0006 discharges the mandatory review below, including the review renewed for 3.0.0 (due by 2027-06-30 or the first 3.1.0 release candidate). This record is kept unchanged as decision history.

Accepted on 2026-09-12. Reviewed and renewed for 3.0.0 on 2026-12-03. Review again no later than 2027-06-30 or before the first 3.1.0 release candidate, whichever occurs first.

Decision owner: [@cdcavell](https://github.com/cdcavell), repository and package publishing owner.

## Context

NetCoreApplicationTemplate publishes a NuGet template package and an OCI image. The OCI image is signed by digest with Cosign keyless signing, but that signature does not cover the NuGet package. NuGet Trusted Publishing authenticates the protected GitHub Actions workflow to NuGet.org; it is publisher authentication and is not an author signature embedded in the `.nupkg`.

The repository currently has one maintainer. Introducing NuGet author signing requires a project-controlled code-signing certificate, secure certificate custody, timestamping, rotation and revocation procedures, NuGet.org certificate registration, and a recovery path that does not depend on one person's workstation. Those operational controls are not yet in place.

SBOMs, Source Link metadata, release tags, hashes, and GitHub artifact attestations improve traceability but are separate trust signals. None is represented as a substitute for NuGet package signing.

## Decision

Defer NuGet author signing for the `NetCoreApplicationTemplate` package until the review deadline or an earlier trigger below. Continue publishing only through the protected `template-package-publish` environment and NuGet Trusted Publishing.

For every new tagged release, publish durable evidence for the exact `.nupkg`: an SPDX SBOM, SHA-256 hash, source tag and commit, and GitHub build-provenance attestations. Attach the evidence to the GitHub Release and record it in `release-evidence-manifest.json`.

Keep the following controls explicitly separate:

- Cosign signs the published OCI image digest; that signature does not cover the package.
- A separate Cosign keyless blob signature covers the exact `.nupkg` attached to the GitHub Release (see the amendment below); it is not a NuGet author signature.
- NuGet Trusted Publishing authorizes the workflow to publish the package.
- GitHub artifact attestations bind workflow provenance to the package and evidence files.
- SBOMs, Source Link, release tags, and retained SHA-256 hashes support inspection and correlation.
- NuGet package author signing remains absent until this decision is replaced.

Re-evaluate this decision immediately if a consumer or registry requires signed packages, package ownership or maintainership expands, publication becomes fully automated, a relevant supply-chain incident occurs, or a practical project-controlled certificate service becomes available.

Adopting package signing requires a replacement ADR that identifies the certificate owner and storage boundary, timestamp authority, NuGet.org registration, workflow integration, rotation schedule, revocation and incident response, verification commands, and recovery ownership.

## Consequences

Consumers can durably retrieve package identity, composition, hash, source commit, and provenance evidence from the corresponding GitHub Release. They must nevertheless accept the residual risk that the `.nupkg` has no NuGet author signature.

The review is time-bounded and owner-assigned instead of being an open-ended deferral. Release reviews must not describe Cosign, Trusted Publishing, provenance, or an SBOM as package signing.

The release workflows become coupled at the evidence-publication boundary: both protected publish jobs must finish so the unified release manifest can be assembled and verified.

## 3.0.0 Review and Renewed Deferral (2026-12-03)

The mandatory pre-3.0.0 review found no change to the custody and continuity constraints behind the original decision. The repository and package remain solo-maintained. There is still no project-controlled code-signing certificate service with documented shared custody, timestamping, NuGet.org registration, rotation, revocation, incident response, and recovery ownership independent of one workstation and one maintainer.

NuGet author signing therefore remains deferred through the next review date above. This is a renewed decision, not an inference from Sigstore or NuGet.org repository signing. Consumers whose policy requires an author signature cannot consume the package as compliant. Consumers whose policy accepts the NuGet.org repository signer can validate the repository-signed bytes served by NuGet.org; consumers of a private/local unsigned candidate must keep `signatureValidationMode=accept` or provide an author-signed package trusted by their policy. Verification must not be disabled to bypass a failure.

The 3.0.0 release gate adds clean .NET 11 policy tests for a valid repository-signed package, an unsigned local-feed candidate under both `accept` and `require`, a tampered signed package, and a signed package excluded by the configured trusted-signer policy. It separately validates the exact GitHub Release package with its detached Sigstore bundle before publication and the repository-signed package NuGet.org serves after publication. These tests do not supply the missing author signature and do not change the deferral.

## Amendment: Sigstore signature for the GitHub Release package (2026-11-12)

[Issue #698](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/698) extends the existing Cosign keyless signing to the template package. For releases after `v2.11.9`, the protected `publish-template` job signs the exact validated `.nupkg` with `cosign sign-blob` using its GitHub Actions OIDC identity, attaches the package and its `*.sigstore.json` bundle to the GitHub Release, and verifies the bundle against the exact `publish-template-package.yml` release-tag identity before NuGet publication.

This amendment does not adopt NuGet author signing and does not change the decision or review date above:

| Signal | Status | What it covers |
| --- | --- | --- |
| Sigstore blob signature for the `.nupkg` | Adopted for releases after `v2.11.9` | The exact package bytes attached to the GitHub Release, bound to the protected release workflow identity |
| Cosign image signature | Adopted | The published OCI image digest only |
| NuGet Trusted Publishing | Adopted | Authorization of the workflow to publish to NuGet.org; no signature in the package |
| NuGet.org repository signature | Applied by NuGet.org | The bytes NuGet.org serves; not an NCAT signature |
| NuGet author signing | Deferred by this ADR | Would bind the package to a project-controlled certificate |

NuGet.org repository-signs packages on ingestion, so the Sigstore bundle does not verify the NuGet.org copy, and NuGet tooling does not evaluate the bundle during install. A consumer or registry that requires NuGet author-signed packages is not satisfied by the bundle. Signer identities, verification commands, trust roots, and failure behavior are documented in [Container Release Publishing](../articles/container-publish.md#release-signatures).

## Alternatives Considered

- Sign immediately with a maintainer-controlled certificate. Rejected because durable certificate custody, rotation, revocation, timestamping, and recovery controls are not yet established.
- Treat NuGet Trusted Publishing as package signing. Rejected because it authenticates publication but does not place an author signature in the package.
- Rely only on temporary GitHub Actions artifacts. Rejected because their retention expires while published packages remain available.

## Related References

- [Issue #506](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/506)
- [Security Policy](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/SECURITY.md)
- [Release Checklist and Runbook](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/RELEASE.md)
- [Container Release Publishing](../articles/container-publish.md)
