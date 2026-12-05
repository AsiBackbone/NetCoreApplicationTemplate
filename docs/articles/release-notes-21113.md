# NetCoreApplicationTemplate 2.11.13 Release Notes

2.11.13 is a patch release for the .NET 10 template. It services SAML authentication and pinned container images,
strengthens security and release validation, and keeps framework-coupled dependencies on their .NET 10-compatible
lines. It does not move the template to .NET 11.

## Dependency and container servicing

`Sustainsys.Saml2.AspNetCore2` is updated from 2.11.1 to 2.11.2, with the affected package lock files refreshed. The
pinned .NET 10 SDK and ASP.NET Core runtime container image digests are also refreshed. The image tags, target
framework, Dockerfile structure, template options, and intended application behavior remain unchanged.

Serilog 11 requires Microsoft.Extensions 11 and is therefore deferred to the coordinated .NET 11 migration. This
release continues to use the reviewed .NET 10-aligned Serilog packages.

## Security and release assurance

The package-generated application now receives a bounded OWASP ZAP DAST scan in CI. The scan is restricted to its
loopback origin, requires a canary proving that analysis occurred, enforces a time limit, and fails the required
template smoke check on unsuppressed Medium or High alerts. Low and Informational alerts remain report-only, and any
suppression must be narrowly reviewed and documented.

Documentation validation now enforces the shared meta Content Security Policy on generated DocFX pages. It verifies
policy placement, executable-script hashes, same-origin external scripts, URL-bearing attributes, MIME essence, and
the absence of inline event handlers and executable `javascript:` URLs.

Release assurance adopts the organization signing policy and distinguishes NuGet.org repository signatures,
Sigstore bundles, provenance, Source Link, package hashes, Trusted Publishing, and runtime governance signatures.
NuGet author signing is not required under the adopted policy.

CI now includes a bit-for-bit repeatability check using independent clean builds and empty NuGet caches. Harden-Runner
allow-list enforcement and pinned action maintenance are also refreshed.

## Compatibility

This is a backward-compatible patch release for the feature-complete 2.x line. The package ID, template identities,
short name, supported options, public application surface, and `net10.0` target remain unchanged. Existing generated
applications are not modified automatically.

## Updating

Install the template with `dotnet new install NetCoreApplicationTemplate::2.11.13`. Updating the template package
affects future scaffolds; existing generated applications retain their current dependencies and container digests
until updated separately.

See the [changelog](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/CHANGELOG.md) for the complete
change list.
