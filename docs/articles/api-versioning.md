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

### Security and deployment assurance

Non-development exposure is an explicit opt-in and requires the existing
administrator authorization policy even when fallback authorization is disabled.
Authentication-disabled deployments cannot opt into non-development exposure.
Development uses the normal application authorization posture. Document access
is distinct from authorization of the described operations.

The native documents deliberately omit request-derived server addresses, even
behind a trusted reverse proxy. Paths are relative to the application base;
consumers must supply a trusted deployment base URL, including any hosting
prefix. Configure `AllowedHosts`, trusted proxy addresses/networks, and allowed
forwarded hosts for the actual deployment. Enable `XForwardedPrefix` only when
an explicitly trusted proxy supplies the application prefix. Do not use client
headers as a source of deployment configuration. The sample deprecated API's
successor Link includes the effective `PathBase` without using the request host.

Regression tests exercise default environment exposure, disabled-authentication
startup rejection, administrator versus ordinary/anonymous document access,
security headers, trusted/untrusted forwarding, and a prefixed successor link.
They use synthetic proxy addresses and credentials, not live services.
No interactive documentation, middleware reordering or authorization bypass is
introduced. Existing global rate limiting, HTTPS and antiforgery protections
remain applicable according to their existing configuration; OpenAPI documents
do not grant permission to invoke API operations.

### Reviewed application-information contract

The two documents distinguish the URL-segment and header-negotiated forms
with stable, version-specific operation identifiers. The version header uses
the configured name and is required on the header route unless omission selects
this document's configured default version. On the URL route the header is
optional and, when supplied, must agree with the URL version.

Successful responses describe version-reporting headers when enabled,
deprecation and successor links for deprecated versions, and Sunset only when
a removal date is configured. The cookie-authenticated baseline advertises the
actual session cookie name rather than bearer authentication. When the sample
endpoint is anonymous, no cookie requirement is advertised. The metadata is
not an authorization grant. New controllers require their own contract and
security metadata review; these sample-specific additions are not a general
policy-to-OpenAPI translator.

### Independent specification validation

To export the actual runtime documents from the integration tests without
mapping a production endpoint, run the following from the repository root
in PowerShell. Use a fresh output directory for each validation run:

```powershell
$env:NCAT_OPENAPI_CONTRACT_EXPORT = Join-Path (Get-Location) 'artifacts/openapi-contracts'
dotnet test --solution NetCoreApplicationTemplate.slnx --configuration Release --no-build --no-restore
Remove-Item Env:NCAT_OPENAPI_CONTRACT_EXPORT
```

The tests export four documents (anonymous and cookie postures, each for v1
and v0.9). In an isolated Python environment install a reviewed version of
[openapi-spec-validator](https://pypi.org/project/openapi-spec-validator/) and
validate each exported document:

```powershell
Get-ChildItem artifacts/openapi-contracts/*.json | ForEach-Object {
    python -m openapi_spec_validator $_.FullName
    if ($LASTEXITCODE -ne 0) { throw "OpenAPI validation failed: $($_.Name)" }
}
```

Record the validator version and results. This is a separate maintainer
validation step, not a new consumer dependency or an automated CI gate yet.
Specification validation complements, but does not replace, runtime contract
tests. No parser or gateway interoperability is asserted without evidence.

### Final compatibility assurance

The sample contract describes conditional global rate limiting with a 429
response, optional Retry-After header, Problem Details and plain-text fallback.
The Problem Details schema permits additional fields and does not require
optional tracing fields. Version selection errors and unmatched routes retain
their existing status descriptions; error bodies depend on negotiation and
middleware, so no universal error-body schema is promised.
The new tests exercise the document endpoint itself under the global limiter,
HTTPS redirection with an explicit HTTPS port, and direct Host rejection with
an explicit `AllowedHosts` configuration. Permissive host configurations are
not claimed to reject arbitrary hosts.

The AV0029 Web-project exception covers both the explicit native registration
and Microsoft's generated XML-comment support. The AV0030 suppression is local
to `MapOpenApi()`: named v1 and v0.9 documents are registered separately and
filtered by API Explorer group, rather than using the optional versioning
adapter. The upstream [AV0030 guidance](https://dotnet.github.io/aspnet-api-versioning/diagnostic/av0030.html)
addresses a single-document design; NCAT's separate-document exception is
instead justified by its contract tests. Revisit both exceptions when upgrading
API Versioning or OpenAPI; do not expand the suppressions or disable analyzers.

Build-time application startup for contract generation remains deferred. The
host registers data access, authentication providers and hosted services;
there is no established side-effect-free build startup path. The existing
opt-in test export is the supported validation route, not a build artifact
contract. Run it in a fresh directory, verify exactly the four expected files
and validate each with an independently installed, reviewed validator. Record
its version, exit results and the implementation commit in issue #779.

ReferenceApplication review: its main branch currently targets net10.0 with
SDK 10.0.400 and centrally manages AsiBackbone 7.5.6 and Asp.Versioning.Mvc
10.2.1. NCAT 3.0's net11.0 scaffold and native OpenAPI dependencies are a
baseline refresh, not an in-place package update. Follow its documented
[refresh procedure](https://asibackbone.github.io/ReferenceApplication/walkthrough/refresh-ncat-baseline.html)
using identical scaffold inputs, preserve host-owned governance changes,
review dependency resolution and lock files, and run the downstream tests.
Review its actual versioned controllers and authorization metadata before
exposing documents. No downstream repository was modified or runtime
compatibility established by this review.

Release assurance requires successful locked restore, repository tests,
format verification, six generated variants, coverage, security gates and
repeatability. Routine CI may omit macOS under the conditional matrix; run
full cross-platform CI with `include_macos=true` before release and retain
PR-only dependency review evidence separately. Record the exact commit and
workflow results; successful routine CI alone is not full release assurance.

## Production Guidance

For production APIs:
- Prefer a consistent versioning strategy across the application.
- Avoid mixing URL and header versioning on the same endpoint unless clients need both.
- Keep old API versions available long enough for client migration.
- Document deprecated versions before removing them.
- Add tests for each supported API version.

