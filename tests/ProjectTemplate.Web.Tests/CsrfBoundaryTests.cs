using System.Net;
using System.Text;
using Microsoft.AspNetCore.Authorization;
using Microsoft.AspNetCore.Mvc;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

/// <summary>Exercises the actual MVC filter and browser metadata pipeline.</summary>
public sealed class CsrfBoundaryTests
{
    [Theory]
    [InlineData(false, null, null, false, false, 400)]
    [InlineData(true, null, null, false, false, 400)]
    [InlineData(false, "same-origin", "https://localhost", false, false, 400)]
    [InlineData(true, "same-origin", "https://localhost", false, false, 400)]
    [InlineData(false, "same-origin", "https://localhost", true, false, 200)]
    [InlineData(true, "same-origin", "https://localhost", true, false, 200)]
    [InlineData(false, null, null, true, false, 200)]
    [InlineData(true, null, "https://localhost", true, false, 200)]
    [InlineData(true, "same-site", "https://sibling.localhost", false, false, 400)]
    [InlineData(true, "cross-site", "https://other.example.test", false, false, 400)]
    [InlineData(true, null, "https://other.example.test", false, false, 400)]
    [InlineData(true, "invalid", "not-an-origin", false, false, 400)]
    [InlineData(false, "same-origin", "https://localhost", false, true, 400)]
    [InlineData(true, "same-origin", "https://localhost", false, true, 400)]
    [InlineData(false, "same-origin", "https://localhost", true, true, 200)]
    [InlineData(true, "same-origin", "https://localhost", true, true, 200)]
    [InlineData(true, null, null, true, true, 200)]
    [InlineData(true, "cross-site", "https://other.example.test", false, true, 400)]
    public async Task UnsafeMvcRequest_RequiresTokenBeforeMutation(
        bool cookieAuthentication, string? fetchSite, string? origin, bool includeToken, bool json, int expectedStatus)
    {
        using ApplicationWebApplicationFactory baseline = CreateFactory(cookieAuthentication);
        var probe = new CsrfMutationProbe();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
            builder.ConfigureServices(services => services.AddSingleton(probe)));
        using HttpClient client = factory.CreateHttpsClient();
        if (cookieAuthentication)
        {
            string signInToken = await GetTokenAsync(client);
            using FormUrlEncodedContent signInContent = new(new Dictionary<string, string>
            {
                ["__RequestVerificationToken"] = signInToken,
                ["userName"] = "csrf-boundary-user"
            });
            using HttpResponseMessage signIn = await client.PostAsync("/test/authentication/cookie-sign-in",
                signInContent, TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.OK, signIn.StatusCode);
            using HttpResponseMessage protectedResponse = await client.GetAsync("/test/authentication/protected",
                TestContext.Current.CancellationToken);
            Assert.Equal(HttpStatusCode.OK, protectedResponse.StatusCode);
        }

        // Issue the request token after establishing the identity; tokens are identity-bound.
        string token = await GetTokenAsync(client);
        using HttpRequestMessage request = new(HttpMethod.Put, json ? "/test/csrf-boundary/json" : "/test/csrf-boundary/form");
        if (fetchSite is not null)
        {
            Assert.True(request.Headers.TryAddWithoutValidation("Sec-Fetch-Site", fetchSite));
        }
        if (origin is not null)
        {
            Assert.True(request.Headers.TryAddWithoutValidation("Origin", origin));
        }
        if (json)
        {
            request.Content = new StringContent("\"mutation\"", Encoding.UTF8, "application/json");
            if (includeToken)
            {
                request.Headers.Add("RequestVerificationToken", token);
            }
        }
        else
        {
            Dictionary<string, string> form = new() { ["value"] = "mutation" };
            if (includeToken)
            {
                form["__RequestVerificationToken"] = token;
            }
            request.Content = new FormUrlEncodedContent(form);
        }

        using HttpResponseMessage response = await client.SendAsync(request, TestContext.Current.CancellationToken);
        Assert.Equal((HttpStatusCode)expectedStatus, response.StatusCode);
        Assert.Equal(expectedStatus == 200 ? 1 : 0, probe.Count);
        if (expectedStatus == 200)
        {
            Assert.Equal(cookieAuthentication, probe.Authenticated);
        }
    }

    [Fact]
    public async Task SafeRequest_DoesNotRequireTokenOrMutate()
    {
        using ApplicationWebApplicationFactory baseline = CreateFactory(false);
        var probe = new CsrfMutationProbe();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
            builder.ConfigureServices(services => services.AddSingleton(probe)));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpRequestMessage request = new(HttpMethod.Get, "/test/csrf-boundary/safe");
        request.Headers.Add("Sec-Fetch-Site", "cross-site");
        using HttpResponseMessage response = await client.SendAsync(request, TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal(0, probe.Count);
    }

    private static ApplicationWebApplicationFactory CreateFactory(bool cookieAuthentication)
    {
        return ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(new Dictionary<string, string?>
        {
            ["ProjectTemplate:Authentication:Enabled"] = cookieAuthentication ? "true" : "false",
            ["ProjectTemplate:Authentication:Cookie:Enabled"] = cookieAuthentication ? "true" : "false"
        });
    }

    private static async Task<string> GetTokenAsync(HttpClient client)
    {
        using HttpResponseMessage response = await client.GetAsync("/test/authentication/antiforgery-token",
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        string token = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);
        Assert.False(string.IsNullOrWhiteSpace(token));
        return token;
    }
}

/// <summary>Per-host observable side effect; never registered in the production application.</summary>
public sealed class CsrfMutationProbe
{
    private int _count;

    public int Count => Volatile.Read(ref _count);

    public bool Authenticated { get; private set; }

    public void Record(bool authenticated)
    {
        Authenticated = authenticated;
        Interlocked.Increment(ref _count);
    }
}

/// <summary>Test-only endpoints exercising both form and JSON model binding.</summary>
[ApiController]
[AllowAnonymous]
[Route("test/csrf-boundary")]
public sealed class CsrfBoundaryTestController : ControllerBase
{
    [HttpPut("form")]
    public IActionResult FormMutation([FromForm] string value, [FromServices] CsrfMutationProbe probe)
    {
        probe.Record(User.Identity?.IsAuthenticated == true);
        return Ok(value);
    }

    [HttpPut("json")]
    public IActionResult JsonMutation([FromBody] string value, [FromServices] CsrfMutationProbe probe)
    {
        probe.Record(User.Identity?.IsAuthenticated == true);
        return Ok(value);
    }

    [HttpGet("safe")]
    public IActionResult Safe()
    {
        return Ok();
    }
}
