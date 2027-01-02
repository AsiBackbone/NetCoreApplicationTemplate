using System.Net;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Exercises the effective authorization and antiforgery posture from the generated appsettings file. Because this
/// test is template content, the installed-package matrix runs it for every authProvider and dbProvider combination.
/// </summary>
public sealed class GeneratedSecurityPostureTests
{
    [Fact]
    public async Task GeneratedPosture_ProtectsAndExposesExpectedRoutes()
    {
        using ApplicationWebApplicationFactory factory = new(new Dictionary<string, string?>());
        IConfiguration configuration = factory.Services.GetRequiredService<IConfiguration>();
        bool authenticationEnabled = configuration.GetValue<bool>("ProjectTemplate:Authentication:Enabled");
        bool authenticatedFallback = configuration.GetValue<bool>(
            "ProjectTemplate:Authorization:RequireAuthenticatedUserByDefault");

        Assert.Equal(authenticationEnabled, authenticatedFallback);

        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage fallback = await client.GetAsync(
            "/test/authentication/fallback",
            TestContext.Current.CancellationToken);
        using HttpResponseMessage anonymous = await client.GetAsync(
            "/test/authentication/anonymous",
            TestContext.Current.CancellationToken);
        using HttpResponseMessage protectedRoute = await client.GetAsync(
            "/test/authentication/protected",
            TestContext.Current.CancellationToken);
        using HttpResponseMessage unsafeRoute = await client.PutAsync(
            "/test/authentication/unannotated-unsafe",
            content: null,
            cancellationToken: TestContext.Current.CancellationToken);
        using HttpResponseMessage liveHealth = await client.GetAsync(
            "/health/live",
            TestContext.Current.CancellationToken);

        Assert.Equal(
            authenticationEnabled ? HttpStatusCode.Unauthorized : HttpStatusCode.OK,
            fallback.StatusCode);
        Assert.Equal(HttpStatusCode.OK, anonymous.StatusCode);
        Assert.Equal(HttpStatusCode.Unauthorized, protectedRoute.StatusCode);
        Assert.Equal(HttpStatusCode.BadRequest, unsafeRoute.StatusCode);
        Assert.Equal(HttpStatusCode.OK, liveHealth.StatusCode);
    }
}
