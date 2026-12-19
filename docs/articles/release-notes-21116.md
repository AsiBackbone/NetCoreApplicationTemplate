# NetCoreApplicationTemplate 2.11.16 Release Notes

2.11.16 is a backward-compatible security-assurance and maintenance release for the feature-complete .NET 10
template. It strengthens the interpretation of bounded ZAP results, repairs the stable-release workflow permission
contract, and refreshes pinned build and automation dependencies. It does not move the template to .NET 11.

## ZAP result and suppression assurance

The DAST job summary now leads with the target, overall gate verdict, configured threshold, and number of
unsuppressed instances at or above that threshold. Scope enforcement and the scanner canary remain separate
prerequisites, so either failure is visible and cannot be mistaken for a clean application scan. High, Medium, Low,
and Informational rows always report detected, suppressed, and unsuppressed instance counts, followed by rule-level
detail.

The single reviewed login `ReturnUrl` suppression is narrower. In addition to the exact rule and anchored URL shape,
it requires the expected parameter, Low-confidence classification, and present-but-empty evidence. A different
parameter, stronger or unknown confidence, new evidence, or missing required scanner data remains unsuppressed. The
entry also has an explicit review date. Applied, unused, and expired suppressions are explained without copying query
values, credentials, cookies, payloads, or response evidence into the job summary.

## Release and dependency maintenance

The two stable-release calls to the reusable container workflow now grant the workflow's validated permission
superset while its individual jobs keep their narrower runtime tokens. This prevents GitHub Actions from rejecting a
release-tag run during reusable-workflow startup.

The pinned .NET SDK container image digest is refreshed while retaining the 10.0.405 SDK tag, .NET 10 feature band,
and `net10.0` target. Pinned workflow dependencies are also serviced, including Harden-Runner 2.24.1, CodeQL 4.39.7,
the GitHub App token action 3.5.0, and the release pull-request action 8.1.4. Immutable commit-SHA pinning remains in
place.

## Compatibility

The package ID, template identities, short name, supported options, public application surface, generated behavior,
and `net10.0` target remain unchanged. Existing generated applications are not modified automatically.

## Updating

Install the template with `dotnet new install NetCoreApplicationTemplate::2.11.16`. Updating the package affects
future scaffolds; it does not update applications that were already generated.

See the [changelog](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/CHANGELOG.md) for the complete
change list.
