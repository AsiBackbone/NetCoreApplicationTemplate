# NetCoreApplicationTemplate 2.11.15 Release Notes

2.11.15 is a container-security and release-safety hotfix for the .NET 10 template. It replaces the affected Ubuntu
runtime layer and makes exact-image container preflight a prerequisite for NuGet publication. It does not move the
template to .NET 11.

## Container security recovery

The 2.11.14 template package and package evidence were published, but signed-container publication stopped when Trivy
reported HIGH findings for `libc6` and `libc-bin`, both associated with CVE-2026-136270 in the pinned Ubuntu 24.04
runtime layer. The Microsoft Ubuntu and Ubuntu-chiseled .NET 10.0.16 images still contained the affected `glibc`
package during 2.11.15 preparation.

The final runtime stage now uses Microsoft's .NET 10.0.16 Azure Linux 3.0 ASP.NET image, pinned by immutable
multi-architecture digest. Trivy 0.70.0 with a fresh vulnerability database reported no HIGH or CRITICAL findings in
the replacement Linux x64 runtime image. The SDK build stage remains on .NET 10.0.405.

The runtime distribution changes, but the supported framework, Microsoft ASP.NET runtime family, built-in non-root
application user, exposed port, application files, health endpoints, and intended application behavior remain the
same.

## Publication ordering

Stable publication now builds the production container, exports it to a tar archive, scans that exact archive, and
enforces the HIGH/CRITICAL threshold before the NuGet publication job can start. A failed container scan
therefore leaves neither a NuGet package nor a GHCR image for the candidate version.

The package job retains the `template-package-publish` environment for NuGet Trusted Publishing identity, but the
environment has no required-reviewer rule or wait timer. After package publication, the container job downloads and
publishes the retained, already-scanned image archive from the same workflow run. It does not rebuild the image after
the gate, and the retained image and evidence artifacts remain available for 30 days.

To conserve limited GitHub-hosted macOS capacity, pull requests retain Linux and Windows template smoke tests while
release tags add the macOS leg. Package publication waits for that release-only macOS result before NuGet publication.

Because publication no longer waits for environment approval, the stable-release workflow now fails closed unless the
release tag resolves to the current protected `main` tip produced by a merged pull request. It also verifies all 12
baseline checks—using the merged pull-request head for the PR-only dependency review—and the release-only macOS check.

## Compatibility

This is a backward-compatible patch release for the feature-complete 2.x line. The package ID, template identities,
short name, supported options, public application surface, and `net10.0` target remain unchanged. Existing generated
applications are not modified automatically.

## Updating

Install the template with `dotnet new install NetCoreApplicationTemplate::2.11.15`. Updating the template package
affects future scaffolds. Existing generated applications should update their Dockerfile runtime image, then rebuild
and scan the resulting application image before deployment.

See the [changelog](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/CHANGELOG.md) for the complete
change list.
