using System.Net;
using System.Net.Http.Headers;
using System.Text.Json;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Provides integration tests for the unhandled-exception path through the centralized error-handling pipeline.
/// </summary>
/// <remarks>
/// Error handling is registered once, by <c>UseProblemDetails()</c>. These tests exercise an unhandled exception end
/// to end through the pipeline, so a second environment-aware error-handling registration added alongside it would
/// have to keep these behaviors intact. Status-code responses are covered separately by
/// <see cref="AdvertisedBehaviorTests" />; this file covers the thrown-exception path, which was otherwise only
/// tested at the handler level, below the middleware ordering.
/// </remarks>
public sealed class ErrorHandlingPipelineTests
{
    /// <summary>
    /// Verifies that an unhandled exception on an API-shaped request produces a Problem Details response.
    /// </summary>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Fact]
    public async Task UnhandledException_OnApiShapedRequest_ReturnsProblemDetails()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using var request = new HttpRequestMessage(
            HttpMethod.Get,
            "/test/advertised-behavior/problem-details");

        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));

        using HttpResponseMessage response = await client.SendAsync(
            request,
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
        Assert.Equal("application/problem+json", response.Content.Headers.ContentType?.MediaType);

        using var document = JsonDocument.Parse(
            await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));

        Assert.Equal(500, document.RootElement.GetProperty("status").GetInt32());
    }

    /// <summary>
    /// Verifies that an unhandled exception on a browser-shaped request produces the re-executed error page.
    /// </summary>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Fact]
    public async Task UnhandledException_OnBrowserShapedRequest_ReturnsErrorPage()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using var request = new HttpRequestMessage(
            HttpMethod.Get,
            "/test/advertised-behavior/problem-details");

        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("text/html"));

        using HttpResponseMessage response = await client.SendAsync(
            request,
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.InternalServerError, response.StatusCode);
        Assert.Equal("text/html", response.Content.Headers.ContentType?.MediaType);
    }

    /// <summary>
    /// Verifies that an unhandled exception does not leak exception detail outside Development.
    /// </summary>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Fact]
    public async Task UnhandledException_DoesNotLeakExceptionDetail()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using var request = new HttpRequestMessage(
            HttpMethod.Get,
            "/test/advertised-behavior/problem-details");

        request.Headers.Accept.Add(new MediaTypeWithQualityHeaderValue("application/json"));

        using HttpResponseMessage response = await client.SendAsync(
            request,
            TestContext.Current.CancellationToken);

        string body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.DoesNotContain("Invalid advertised behavior test request.", body, StringComparison.Ordinal);
        Assert.DoesNotContain("ArgumentException", body, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies that a direct request to the error route does not receive the status code it asked for.
    /// </summary>
    /// <param name="requestedStatusCode">The status code supplied in the route.</param>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    /// <remarks>
    /// The error route is anonymous because it serves errors for unauthenticated requests. Honoring its route
    /// value let any caller select the response status, including values outside the range the error page
    /// serves, and produce an error-page log entry per request.
    /// </remarks>
    [Theory]
    [InlineData(0)]
    [InlineData(200)]
    [InlineData(418)]
    [InlineData(500)]
    [InlineData(999)]
    public async Task DirectRequestToErrorRoute_DoesNotHonorTheRequestedStatusCode(int requestedStatusCode)
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(
            new Uri($"/Home/Error/{requestedStatusCode}", UriKind.Relative),
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    /// <summary>
    /// Verifies that a direct request to the error route with no status code is also treated as not found.
    /// </summary>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Fact]
    public async Task DirectRequestToErrorRouteWithoutStatusCode_IsNotFound()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(
            new Uri("/Home/Error", UriKind.Relative),
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    /// <summary>
    /// Verifies that a genuine missing page still reaches the error page with its real status code.
    /// </summary>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Fact]
    public async Task GenuineMissingPage_StillReachesTheErrorPageWithItsRealStatusCode()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(
            new Uri("/no-such-browser-page", UriKind.Relative),
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
        Assert.Equal("text/html", response.Content.Headers.ContentType?.MediaType);

        string body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);
        Assert.Contains("Request ID", body, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// Verifies that an unsafe browser request without an antiforgery token keeps its original error status.
    /// </summary>
    /// <param name="signedIn">Whether the request carries an authentication cookie.</param>
    /// <param name="method">The unsafe HTTP method.</param>
    /// <param name="path">The requested path.</param>
    /// <param name="expectedStatusCode">The status the original request produced.</param>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    /// <remarks>
    /// The pipeline re-executes the error route with the original method, so the global antiforgery filter would
    /// otherwise reject the error page itself and replace the original status with an empty 400.
    /// </remarks>
    [Theory]
    [InlineData(true, "POST", "/Account/AccessDenied", 405)]
    [InlineData(true, "PUT", "/Account/AccessDenied", 405)]
    [InlineData(true, "PATCH", "/Account/AccessDenied", 405)]
    [InlineData(true, "DELETE", "/Account/AccessDenied", 405)]
    [InlineData(true, "POST", "/no-such-page", 404)]
    [InlineData(true, "PUT", "/no-such-page", 404)]
    [InlineData(true, "PATCH", "/no-such-page", 404)]
    [InlineData(true, "DELETE", "/no-such-page", 404)]
    [InlineData(false, "POST", "/Account/AccessDenied", 405)]
    [InlineData(false, "POST", "/no-such-page", 404)]
    public async Task UnsafeRequestWithoutToken_KeepsOriginalStatusAndErrorPage(
        bool signedIn, string method, string path, int expectedStatusCode)
    {
        using ApplicationWebApplicationFactory factory = CreateCookieFactory(signedIn);
        using HttpClient client = factory.CreateHttpsClient();

        if (signedIn)
        {
            await SignInAsync(client);
        }

        using HttpRequestMessage request = new(new HttpMethod(method), path);
        using HttpResponseMessage response = await client.SendAsync(request, TestContext.Current.CancellationToken);

        await AssertErrorPageAsync(response, expectedStatusCode);
    }

    /// <summary>
    /// Verifies that an exception thrown while handling an unsafe request without a token is still reported as 500.
    /// </summary>
    /// <param name="formStatusCode">An optional form value sharing the error route parameter's name.</param>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Theory]
    [InlineData(null)]
    [InlineData("404")]
    public async Task UnhandledException_OnUnsafeRequestWithoutToken_ReturnsErrorPage(string? formStatusCode)
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using FormUrlEncodedContent? form = formStatusCode is null
            ? null
            : new(new Dictionary<string, string> { ["statusCode"] = formStatusCode });
        using HttpResponseMessage response = await client.PutAsync(
            new Uri("/test/advertised-behavior/unsafe-exception", UriKind.Relative),
            form,
            TestContext.Current.CancellationToken);

        await AssertErrorPageAsync(response, 500);
    }

    /// <summary>
    /// Verifies that logout without a token is still rejected without signing out, and shows the error page.
    /// </summary>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Fact]
    public async Task LogoutWithoutToken_IsStillRejectedWithErrorPage()
    {
        using ApplicationWebApplicationFactory factory = CreateCookieFactory(cookieEnabled: true);
        using HttpClient client = factory.CreateHttpsClient();
        await SignInAsync(client);

        using HttpResponseMessage response = await client.PostAsync(
            new Uri("/Account/Logout", UriKind.Relative),
            content: null,
            TestContext.Current.CancellationToken);

        await AssertErrorPageAsync(response, 400);
        await AssertSignedInAsync(client);
    }

    /// <summary>
    /// Verifies that the error route's antiforgery exemption does not make it usable by a direct unsafe request.
    /// </summary>
    /// <param name="method">The unsafe HTTP method.</param>
    /// <returns>A task that represents the asynchronous test operation.</returns>
    [Theory]
    [InlineData("POST")]
    [InlineData("PUT")]
    [InlineData("PATCH")]
    [InlineData("DELETE")]
    public async Task DirectUnsafeRequestToErrorRoute_IsNotFound(string method)
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpRequestMessage request = new(new HttpMethod(method), "/Home/Error/500");
        using HttpResponseMessage response = await client.SendAsync(request, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    private static ApplicationWebApplicationFactory CreateCookieFactory(bool cookieEnabled)
    {
        string enabled = cookieEnabled ? "true" : "false";

        return ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(new Dictionary<string, string?>
        {
            ["ProjectTemplate:Authentication:Enabled"] = enabled,
            ["ProjectTemplate:Authentication:Cookie:Enabled"] = enabled
        });
    }

    private static async Task SignInAsync(HttpClient client)
    {
        string token = await client.GetStringAsync(
            new Uri("/test/authentication/antiforgery-token", UriKind.Relative),
            TestContext.Current.CancellationToken);

        using FormUrlEncodedContent content = new(new Dictionary<string, string>
        {
            ["__RequestVerificationToken"] = token,
            ["userName"] = "error-page-user"
        });

        using HttpResponseMessage signIn = await client.PostAsync(
            new Uri("/test/authentication/cookie-sign-in", UriKind.Relative),
            content,
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, signIn.StatusCode);

        await AssertSignedInAsync(client);
    }

    private static async Task AssertSignedInAsync(HttpClient client)
    {
        using HttpResponseMessage protectedResponse = await client.GetAsync(
            new Uri("/test/authentication/protected", UriKind.Relative),
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, protectedResponse.StatusCode);
    }

    private static async Task AssertErrorPageAsync(HttpResponseMessage response, int expectedStatusCode)
    {
        Assert.Equal(expectedStatusCode, (int)response.StatusCode);
        Assert.Equal("text/html", response.Content.Headers.ContentType?.MediaType);

        string body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);
        Assert.Contains("Request ID", body, StringComparison.OrdinalIgnoreCase);
    }
}
