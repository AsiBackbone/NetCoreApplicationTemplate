# Error Handling

## .NET 11 antiforgery rejection boundary

An unsafe MVC request rejected by antiforgery validation is expected to return
HTTP 400 without executing the action. Do not infer a universal Problem Details
body from the status: routing, content negotiation and status-code processing
can affect the representation. Authentication challenges and rate limiting may
reject earlier in the pipeline. See [authentication hardening](authentication-hardening.md).

The error page is the one built-in exemption. Error handling re-executes
`/Home/Error/{statusCode}` with the original HTTP method, so the global filter
would otherwise reject the error page and turn a `404`, `405`, or `500` into an
empty `400`. `HomeController.Error` therefore carries `[IgnoreAntiforgeryToken]`.
It only displays the error, and a direct request to it is answered as not found.
The action binds its status parameter only from the error route. A form field
named `statusCode` cannot replace the exception handler's `500` response.
Keep that action free of state changes. The exemption does not apply to the
action that was originally requested.

> **Scope:** This article is the NCAT implementation reference for generated behavior. Broader architectural rationale, alternatives, and tradeoffs live in [ASI Backbone Learning](https://asibackbone.github.io/Learning/); Learning is educational guidance, not a dependency of NCAT behavior.

The application includes centralized error handling for both unhandled exceptions and HTTP status code responses.

Error handling is configured through the application pipeline using:

```csharp
app.UseProblemDetails();
```

This is the single error-handling registration. It adds the developer exception page in Development, or the production exception handler and HSTS (`UseApplicationHsts()`) outside it, and then branches status-code handling between Problem Details responses and the re-executed browser error page.

The error handling behavior is environment-aware:

- In Development, the application uses the developer exception page.
- In non-development environments, unhandled exceptions are routed to `/Home/Error/500`.
- HTTP status code responses are re-executed through `/Home/Error/{statusCode}` for browser-oriented requests.
- The error route serves only requests the pipeline routed to it. A request sent to `/Home/Error/{statusCode}` directly is answered as not found, so the route value cannot select the response status code.
- API, AJAX, and JSON-oriented requests receive Problem Details responses.
- Error responses are user-safe and do not expose exception details in production.
- Error events are logged using source-generated `LoggerMessage` methods.
- The request ID displayed on the error page matches the request ID written to the application logs.


## Implementation Locations

- Pipeline registration order: [`PipelineExtensions.cs`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/src/ProjectTemplate.Web/Extensions/PipelineExtensions.cs)
- API exception conversion: [`ProblemDetailsExceptionHandler.cs`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/src/ProjectTemplate.Web/ErrorHandling/ProblemDetailsExceptionHandler.cs)
- Problem Details customization/classification: [`ProblemDetailsExtensions.cs`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/src/ProjectTemplate.Web/ErrorHandling/ProblemDetailsExtensions.cs), [`ProblemDetailsRequestClassifier.cs`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/src/ProjectTemplate.Web/ErrorHandling/ProblemDetailsRequestClassifier.cs)

## Status Code Pages

Status code pages are handled centrally using:

```csharp
app.UseStatusCodePagesWithReExecute("/Home/Error/{0}");
```

This allows common HTTP responses such as `404 Not Found`, `401 Unauthorized`, and `403 Forbidden` to use the shared error page strategy for browser-oriented requests.

Rate-limit rejections are the exception. The rate limiter writes its own `429 Too Many Requests` response, using Problem Details for API-shaped requests and a short plain-text body otherwise, so a rejection does not re-execute and render the error page. See [Rate Limiting](rate-limiting.md).

Problem Details requests use ASP.NET Core status code pages without re-executing the browser error page.

## Unhandled Exceptions

In non-development environments, unhandled exceptions are routed through:

```csharp
app.UseExceptionHandler("/Home/Error/500");
```

This allows unhandled exceptions to be logged and displayed using the shared error page strategy without exposing sensitive exception details to end users.

## Request ID Correlation

The error page displays the same request ID that is written to the log entry.

Example browser output:

```text
Request ID: 0HNL9ADUFCPUT:00000009
```

Example log output:

```text
Status code page routed to error page. StatusCode: 404; OriginalPath: /invalid; RemoteIpAddress: (null); TraceIdentifier: 0HNL9ADUFCPUT:00000009
```

This makes it easier to match a user-facing error page with the corresponding application log entry.

## Logging

Error handling logs include:

- Status code routed to the error page.
- Original request path.
- Remote IP address, only when `ProjectTemplate:RequestLogging:IncludeRemoteIpAddress` is `true`; otherwise recorded as null.
- Request ID.
- Exception details for unhandled exceptions.

Log event IDs are centralized in `ApplicationLogEventIds` to keep application logging consistent.

## Centralized Problem Details Error Handling

The application uses centralized error handling to provide consistent responses for both browser and API-style requests.

Browser requests are routed to the standard application error page, such as `/Home/Error/{statusCode}`. API, AJAX, and JSON-oriented requests receive a Problem Details response using the ASP.NET Core `IProblemDetailsService`.

The error action is anonymous because it serves errors for unauthenticated requests, so it does not trust the status code in its own route. It reads `IStatusCodeReExecuteFeature` and `IExceptionHandlerPathFeature` to confirm the pipeline routed the request, takes the status code from `OriginalStatusCode` where available, and constrains it to the 400–599 range the error page serves. A request that arrives without either feature is answered as not found and produces no error-page log entry, which keeps a caller from choosing the response status or generating warning-level entries by requesting the route directly.

Problem Details responses include safe metadata such as:

- HTTP status code.
- Error title.
- Request path.
- Trace ID.
- Request ID.

Detailed exception information is only exposed in the Development environment. Production responses avoid leaking stack traces, exception messages, connection details, secret values, provider metadata, or internal implementation information.

Unhandled exceptions are logged centrally and converted into safe Problem Details responses when the request expects JSON.

## Production Response Safety

For server-side failures in non-development environments, Problem Details responses use a generic detail message:

```text
An unexpected error occurred. Contact support with the request ID.
```

This message gives operators a correlation handle without exposing application internals to the client. Full exception details remain in server-side logs, subject to logging configuration and secret-handling policy.

See [Runtime Readiness Baseline](runtime-readiness.md) for the consolidated release-readiness view.

## Contract References

See [`ProblemDetailsExceptionHandlerTests.cs`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/tests/ProjectTemplate.Web.Tests/ProblemDetailsExceptionHandlerTests.cs), [`ProblemDetailsExtensionsCustomizationTests.cs`](https://github.com/AsiBackbone/NetCoreApplicationTemplate/blob/main/tests/ProjectTemplate.Web.Tests/ProblemDetailsExtensionsCustomizationTests.cs), and [ADR-0002](../adr/0002-use-centralized-application-middleware-pipeline.md).

## Learn the Pattern

For general centralized error-boundary design and alternatives, see [Centralized Error Handling and Problem Details](https://asibackbone.github.io/Learning/aspnetcore/centralized-error-handling-and-problem-details.html).
