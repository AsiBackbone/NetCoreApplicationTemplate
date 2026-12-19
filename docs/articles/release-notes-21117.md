# NetCoreApplicationTemplate 2.11.17 Release Notes

2.11.17 is a container-security hotfix for the feature-complete .NET 10 template. It applies the Azure Linux package
fixes that were available but not yet present in the pinned Microsoft ASP.NET runtime image when the 2.11.16 release
preflight ran. It does not move the template to .NET 11.

## 2.11.16 recovery boundary

The immutable `v2.11.16` tag and empty GitHub Release are retained as the record of the attempted release. Its exact
container preflight reported nine HIGH findings and correctly stopped before package evidence, NuGet publication,
container publication, documentation deployment, or Zenodo archiving. The tag is not moved or reused.

## Azure Linux security fixes

The final runtime stage continues to use the Microsoft ASP.NET 10.0 Azure Linux 3.0 image pinned by immutable digest.
Before the image switches to its built-in non-root user, it installs the exact fixed Azure Linux builds for:

- `expat` and `expat-libs` 2.10.0-3.azl3, addressing CVE-2026-141595;
- the six installed `pcre2` runtime and tool packages at 10.49-1.azl3, addressing CVE-2026-103111; and
- `zstd-libs` 1.5.5-3.azl3, addressing CVE-2026-124851.

Microsoft's Azure Linux repositories provide the same fixed package versions for x64 and ARM64. Package versions are
exact rather than floating, the package cache is removed in the same layer, and no unrelated distribution upgrade is
performed. The explicit layer can be removed after a later pinned Microsoft image includes the same or newer builds
and the resulting exact container passes the release vulnerability gate.

## Compatibility

The package ID, template identities, short name, supported options, public application surface, `net10.0` target,
Microsoft runtime family, non-root user, and port 8080 contract remain unchanged. Container builds require access to
the configured Microsoft Azure Linux package repository. Existing generated applications are not modified
automatically.

## Updating

Install the template with `dotnet new install NetCoreApplicationTemplate::2.11.17`. Updating the package affects
future scaffolds. Existing applications should apply equivalent fixed packages or adopt a later clean Microsoft base
image, then rebuild and scan their exact production container before deployment.

See the [changelog](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/CHANGELOG.md) for the complete
change list.
