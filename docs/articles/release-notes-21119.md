# NetCoreApplicationTemplate 2.11.19 Release Notes

The [2.11.18 container preflight](https://github.com/AsiBackbone/NetCoreApplicationTemplate/actions/runs/51866598070/job/160353741428)
reported five HIGH findings in the final Azure Linux 3.0 image. Publication stopped before the package and
container jobs ran. The original tag and release remain available as a record of that attempt.

## Runtime package updates

The final Docker stage installs two additional security builds from the Microsoft Azure Linux repositories
before switching to the non-root user.

| Package | Pinned version | Findings addressed |
| --- | --- | --- |
| ICU | `72.1.0.3-3.azl3` | CVE-2026-137326 |
| Kerberos (`krb5`) | `1.21.3-9.azl3` | CVE-2026-111423, CVE-2026-137717, CVE-2026-144713, CVE-2026-144714 |

Microsoft provides both packages for x64 and ARM64. The release workflow still requires the exact candidate
image to pass the HIGH and CRITICAL vulnerability gate before publication.

## Compatibility and updating

This patch retains the [SDK 10.0.405 build image refresh](release-notes-21118.md), the pinned ASP.NET runtime
base image and the [earlier Azure Linux fixes](release-notes-21117.md). The target remains `net10.0`.
Template options, the non-root user and port 8080 are unchanged.

After publication, run `dotnet new install NetCoreApplicationTemplate::2.11.19` for future projects.
For existing applications using the same base image, add the two pinned packages to the final stage's
`tdnf` install command, rebuild and scan the image before deployment.
