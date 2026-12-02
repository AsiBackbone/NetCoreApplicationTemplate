# API Versioning

The application includes a foundation for controller-based API versioning.

API versioning helps keep public API routes stable while allowing future versions to evolve without breaking existing clients.

## Default Version

The default API version is configured under `ProjectTemplate:ApiVersioning`.

```json
{
  "ProjectTemplate": {
    "ApiVersioning": {
      "DefaultMajorVersion": 1,
      "DefaultMinorVersion": 0,
      "AssumeDefaultVersionWhenUnspecified": true,
      "ReportApiVersions": true,
      "EnableUrlSegmentVersioning": true,
      "EnableHeaderVersioning": true,
      "HeaderName": "X-API-Version",
      "DeprecatedVersionSunset": null
    }
  }
}
```
The application starts with API version `1.0`.

## Supported Versioning Strategies

The application supports both URL segment and request header versioning.

URL segment example:
```http
GET /api/v1/application-information
```
Header versioning example:
```http
GET /api/application-information
X-API-Version: 1.0
```
URL segment versioning is usually easier to discover and debug. Header versioning can be useful for clients that prefer stable resource URLs.

## Controller Convention

Versioned API controllers should declare the supported API version and include a versioned route.
```csharp
[ApiController]
[ApiVersion("1.0")]
[Route("api/v{version:apiVersion}/example")]
public sealed class ExampleController : ControllerBase
{
}
```
If an endpoint should also support header-based versioning without the version in the URL, add an unversioned route as well.
```csharp
[Route("api/example")]
```

## Response Headers

When `ReportApiVersions` is enabled, responses include API version headers that help clients discover supported and deprecated versions.

A request for a deprecated version also receives `Deprecation: true` and a `Link` header naming the successor version.

The `Sunset` header is advertised only when `DeprecatedVersionSunset` is configured, and is omitted otherwise. A sunset date commits to callers about when a version stops being served, so the template ships none: a date hard-coded here is arbitrary while it is in the future, and misleading once it passes, because every generated application would advertise a removal that already happened. Set it when the application actually retires a version:

```json
"DeprecatedVersionSunset": "2027-06-30T23:59:59+00:00"
```

The value is emitted in RFC 1123 form, as the `Sunset` header requires.

## Release Compatibility

URL segment versioning is the canonical API versioning strategy for the template. The default route convention is:

```text
/api/v{version}/<resource>
```

Header-based versioning with `X-API-Version` remains available as a secondary compatibility option for applications that need stable resource URLs.

After the `v1.0.0` release, changes to documented API route conventions, default API version behavior, or the canonical versioning strategy should be reviewed as release-surface changes. Removing or changing documented route conventions may require a major version. Adding compatible route forms or additional supported API versions may be treated as minor version work.

See [ADR-0003: Record Release Surface and Distribution Strategy](../adr/0003-record-release-surface-and-distribution-strategy.md) for the release-surface decision.

## .NET 11 Compatibility

The following is the historical pre-OpenAPI baseline. Issue #779 introduces
native document generation; see the section below for the new boundary.

Issue [#744](https://github.com/AsiBackbone/NetCoreApplicationTemplate/issues/744)
reviews the OpenAPI 3.x migration against the isolated `release/3.0.0` baseline.
API versioning and OpenAPI document generation are different capabilities.

The reviewed `net11.0` lock files resolve the following versioning packages:

| Package | Web project | Test project | Resolved version |
|:---|:---|:---|:---|
| `Asp.Versioning.Mvc` | Direct | Central transitive | 10.2.1 |
| `Asp.Versioning.Http` | Transitive | Transitive | 10.2.1 |
| `Asp.Versioning.Abstractions` | Transitive | Transitive | 10.2.1 |

The infrastructure and template-package lock files contain none of these
versioning packages. None of the four lock files contains `Asp.Versioning.OpenApi`,
`Microsoft.AspNetCore.OpenApi`, `Microsoft.OpenApi`, Swashbuckle or NSwag.
The central package declarations likewise do not opt into OpenAPI generation.

`Program.cs` registers `AddApplicationApiVersioning`, which configures MVC API
versioning with URL segment and header readers. `PipelineExtensions` maps
controllers and Razor Pages, not an OpenAPI document endpoint. The sample
`ApplicationInformationController` supports current version 1.0 and deprecated
version 0.9. No OpenAPI document generator, transformer or client generation
contract is supplied by these registration paths. DocFX documentation is not
an OpenAPI document service.

The template includes the same application projects and lock files for all six
`authProvider`/`dbProvider` combinations; there is no OpenAPI template option.
The SQL Server exclusion concerns SQLite migration files and tests, not the
API versioning implementation. Issue #739 records successful locked restore,
build and test evidence for all six generated variants in the
[baseline CI run](https://github.com/AsiBackbone/NetCoreApplicationTemplate/actions/runs/46890078106).

**Disposition:** the reported OpenAPI package conflict and OpenAPI 3.1/3.2
output changes do not apply to the reviewed package graph and supported template
contract. No package upgrade, downgrade, forced major version or new OpenAPI
feature is warranted. Schema/status entries, server URLs/PathBase, generated
clients, parser/gateway compatibility and OpenAPI regeneration or opt-out are
not applicable to the supplied baseline. An application that adds OpenAPI must
make and validate those choices separately.

The maintainer-only `eng/Test-ApiVersioningBaseline.ps1` guard checks restored
NuGet assets, central declarations and known source registration/transformer
markers. CI runs it for repository builds, packaged cross-platform smoke tests
and all six packaged option combinations. It is a baseline change detector,
not proof that every possible custom OpenAPI implementation is absent. A future
intentional OpenAPI feature requires a separate contract and a reviewed gate
change. Existing locked restore, warnings-as-errors and API contract tests
remain in place, including URL/header/default negotiation, version reporting,
deprecation and configured/unconfigured Sunset behavior.

The new guard and expanded contract tests must pass on `release/3.0.0` before
closing #744; the earlier baseline CI run is not evidence of these new checks.

## Native OpenAPI (issue #779)

The native Microsoft generator produces OpenAPI 3.1 documents at
`/openapi/v1.json` and `/openapi/v0.9.json`. No Swagger UI is bundled.
The versioned API Explorer supplies version-specific route descriptions;
`Asp.Versioning.OpenApi` is not required by this design.

`ProjectTemplate:OpenApi:Enabled` defaults to false, with a Development
appsettings override to true. Missing configuration disables mapping. Changes
require restart. Environment variable `ProjectTemplate__OpenApi__Enabled`
can override the setting. Development retains the existing fallback policy;
other environments require enabled authentication and the administrator policy.
A document is descriptive, not an execution grant.

Only reviewed versioned controllers in the application API namespace are
included. The initial document names match the sample API versions. Consumers
adding API versions must register and test the corresponding document names.
Server addresses are not inferred from request headers; consumers configure
trusted deployment addresses or resolve the application base explicitly.
Build-time export is deferred until startup side effects and repeatability are
validated. ReferenceApplication should review its dependency baseline and
contract exposure during its next NCAT refresh; no downstream changes are
part of this issue.

## Production Guidance

For production APIs:
- Prefer a consistent versioning strategy across the application.
- Avoid mixing URL and header versioning on the same endpoint unless clients need both.
- Keep old API versions available long enough for client migration.
- Document deprecated versions before removing them.
- Add tests for each supported API version.

