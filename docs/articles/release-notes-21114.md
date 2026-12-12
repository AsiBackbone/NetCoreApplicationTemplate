# NetCoreApplicationTemplate 2.11.14 Release Notes

2.11.14 is a security and dependency-servicing patch for the .NET 10 template. It updates the .NET 10 dependency and
container baselines, remediates a transitive cryptography vulnerability, and strengthens bounded application security
testing and CI network enforcement. It does not move the template to .NET 11.

## Security servicing

The Microsoft .NET dependencies are updated to 10.0.16. A central `Microsoft.Bcl.Cryptography` 10.0.16 pin remediates
the high-severity GHSA-jhxf-6qff-p2jg vulnerability in the transitive dependency graph. Lock files are refreshed, and
the existing vulnerability audit remains enforced without a suppression.

The package-generated loopback application now receives a strictly bounded OWASP ZAP active scan after the passive
scan. The active phase uses Low attack strength, a two-minute overall limit, one-minute per-rule limits, the existing
scope guard, and an alert gate that fails on unsuppressed Medium or High findings. One reviewed Low-confidence false
positive is narrowly scoped to an exact rule and URL pattern.

CI Harden-Runner enforcement now defaults to block mode following three successful cross-platform soak runs. Manual
workflow dispatch retains an explicit audit option for diagnosing newly blocked dependencies before a justified,
narrowly scoped endpoint change is reviewed and the workflow is rerun in block mode.

## Dependency, container, and workflow maintenance

The pinned .NET SDK container image moves from 10.0.404 to 10.0.405, and the ASP.NET Core 10.0 runtime image digest is
refreshed. The pinned CodeQL action moves from 4.39.5 to 4.39.6. The .NET 10 image tags, `net10.0` target, template
options, and intended application behavior remain unchanged.

## Compatibility

This is a backward-compatible patch release for the feature-complete 2.x line. The package ID, template identities,
short name, supported options, public application surface, and target framework are unchanged. Existing generated
applications are not modified automatically.

## Updating

Install the template with `dotnet new install NetCoreApplicationTemplate::2.11.14`. Updating the template package
affects future scaffolds; existing generated applications retain their current dependencies and container digests
until updated separately.

See the [changelog](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/CHANGELOG.md) for the complete
change list.
