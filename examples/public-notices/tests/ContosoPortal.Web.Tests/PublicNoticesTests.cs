using System.Net;
using ContosoPortal.Notices;
using ContosoPortal.Web.Tests.Extensions;
using ContosoPortal.Web.Tests.Infrastructure;

namespace ContosoPortal.Web.Tests;

/// <summary>
/// Checks who can reach the public notices page and the protected home page. The tests use the access settings in the
/// application's own appsettings.json.
/// </summary>
public sealed class PublicNoticesTests
{
    private const string _noticesPath = "/notices";
    private const string _protectedPath = "/";

    [Fact]
    public async Task Notices_AreShown_ToAnonymousVisitor()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(_noticesPath, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Equal("text/html", response.Content.Headers.ContentType?.MediaType);

        string body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.All(PublicNotices.All, notice => Assert.Contains(notice.Title, body, StringComparison.Ordinal));
        AssertSecurityHeaders(response);
    }

    [Fact]
    public async Task Notices_ArePublic_OnlyForGet()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.PostAsync(
            _noticesPath,
            content: null,
            TestContext.Current.CancellationToken);

        AssertRedirectsToLogin(response, _noticesPath);
    }

    [Fact]
    public async Task ProtectedPage_RedirectsAnonymousVisitorToLogin()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(_protectedPath, TestContext.Current.CancellationToken);

        AssertRedirectsToLogin(response, _protectedPath);
        AssertSecurityHeaders(response);
    }

    [Fact]
    public async Task ProtectedPage_IsShown_AfterSignIn()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();
        await SignInAsync(client);

        using HttpResponseMessage response = await client.GetAsync(_protectedPath, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        AssertSecurityHeaders(response);
    }

    private static ApplicationWebApplicationFactory CreateFactory()
    {
        return new ApplicationWebApplicationFactory(new Dictionary<string, string?>());
    }

    /// <summary>
    /// Signs in through a controller that exists only in the test project. It issues the application's real cookie.
    /// </summary>
    private static async Task SignInAsync(HttpClient client)
    {
        string token = await client.GetStringAsync(
            "/test/authentication/antiforgery-token",
            TestContext.Current.CancellationToken);

        using FormUrlEncodedContent form = new(new Dictionary<string, string>
        {
            ["__RequestVerificationToken"] = token,
            ["userName"] = "portal-user"
        });

        using HttpResponseMessage response = await client.PostAsync(
            "/test/authentication/cookie-sign-in",
            form,
            TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    private static void AssertRedirectsToLogin(HttpResponseMessage response, string returnUrl)
    {
        Assert.Equal(HttpStatusCode.Found, response.StatusCode);
        Assert.Equal(
            $"/Account/Login?ReturnUrl={Uri.EscapeDataString(returnUrl)}",
            response.Headers.Location?.PathAndQuery);
    }

    private static void AssertSecurityHeaders(HttpResponseMessage response)
    {
        AssertHeader(response, "X-Content-Type-Options", "nosniff");
        AssertHeader(response, "X-Frame-Options", "DENY");
        AssertHeader(response, "Referrer-Policy", "strict-origin-when-cross-origin");
        AssertHeader(response, "X-Permitted-Cross-Domain-Policies", "none");
        AssertHeader(response, "Cross-Origin-Opener-Policy", "same-origin");
        AssertHeader(response, "Cross-Origin-Resource-Policy", "same-origin");
        AssertHeader(
            response,
            "Permissions-Policy",
            "camera=(), microphone=(), geolocation=(), payment=(), usb=(), fullscreen=(self)");
        AssertHeader(
            response,
            "Content-Security-Policy",
            "default-src 'self'; base-uri 'self'; object-src 'none'; frame-ancestors 'none'; form-action 'self'; img-src 'self' data:; script-src 'self'; style-src 'self';");
    }

    private static void AssertHeader(HttpResponseMessage response, string name, string expected)
    {
        Assert.True(response.Headers.TryGetValues(name, out IEnumerable<string>? values), $"Missing header '{name}'.");
        Assert.Equal(expected, string.Join(", ", values));
    }
}
