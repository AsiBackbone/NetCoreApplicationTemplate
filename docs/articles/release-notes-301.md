# NetCoreApplicationTemplate 3.0.1 Release Notes

3.0.1 is a maintenance patch for the .NET 11 line. It refreshes the container
images and updates packages used by generated applications. The `net11.0` target,
SDK 11.0.101, template options and configuration keys are unchanged.

## Container images

The Dockerfile pins newer builds of the same .NET SDK 11.0.101 and ASP.NET Core
11.0.1 images. In the Linux x64 runtime image, the only operating system packages
that changed are the Ubuntu glibc packages, from `2.43-2ubuntu2.8` to
`2.43-2ubuntu2.9`.

## Package updates

| Package | 3.0.0 | 3.0.1 |
| --- | --- | --- |
| `Serilog.AspNetCore`, `Serilog.Settings.Configuration` | 11.0.0 | 11.0.1 |
| `Serilog.Sinks.Console` | 6.1.1 | 6.1.2 |
| `Serilog.Sinks.File` | 7.0.0 | 8.0.0 |
| OpenTelemetry exporter, hosting, ASP.NET Core and HTTP packages | 1.21.0 | 1.22.0 |
| `AspNet.Security.OAuth.GitHub` | 11.0.0 | 11.0.1 |
| `Sustainsys.Saml2.AspNetCore2` | 2.11.2 | 2.12.0 |
| `Microsoft.SourceLink.GitHub` | 11.0.100 | 11.0.101 |
| `Microsoft.NET.Test.Sdk` | 18.12.0 | 18.13.0 |
| `xunit.v3` | 4.0.3 | 4.0.4 |
| `xunit.runner.visualstudio` | 4.0.1 | 4.0.2 |

Two updates change behavior:

- `Serilog.Sinks.File` 8.0.0 always flushes the log file after a `Fatal` event. This
  is a new major version of the package. The template's logging configuration did not
  need to change.
- `Sustainsys.Saml2.AspNetCore2` 2.12.0 accounts for clock skew in token replay
  protection. Its assemblies are now strong-named, so rebuild any code that
  references them directly.

## Updating

After publication, install the template for new projects with:

```text
dotnet new install NetCoreApplicationTemplate::3.0.1
```

Installing it does not change existing applications. To apply these updates to an
application generated from 3.0.0, follow
[Upgrade a Generated Application](upgrade-generated-application.md). Update the
package versions and the two image digests, regenerate the lock files, then run
your tests.

Applications on 2.x should use the [2.x to 3.0 migration guide](v2-to-v3-migration.md).
See the [3.0.0 release notes](release-notes-300.md) for the changes in the major release.
