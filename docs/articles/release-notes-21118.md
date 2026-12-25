# NetCoreApplicationTemplate 2.11.18 Release Notes

This maintenance patch updates the Docker build stage in newly generated applications.
The Microsoft .NET SDK image stays on 10.0.405. Its pinned SHA-256 digest changes from
`75e4e16` to `20ea3ff` in [PR #834](https://github.com/AsiBackbone/NetCoreApplicationTemplate/pull/834).

## Compatibility

The final ASP.NET runtime image retains the [2.11.17 Azure Linux package fixes](release-notes-21117.md).
The template short name, supported options, generated application behavior and `net10.0` target are unchanged.

## Updating

After publication, run `dotnet new install NetCoreApplicationTemplate::2.11.18` for future projects.
Existing applications can adopt the change by updating the SDK stage in their Dockerfile to the following pin
and rebuilding their image.

```dockerfile
FROM mcr.microsoft.com/dotnet/sdk:10.0.405@sha256:20ea3ff66cb468380b277c332b64cf816a385e44179a11f43fbd9385de4b0f60 AS build
```
