using System.Globalization;
using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Security.Claims;
using System.Security.Cryptography;
using Microsoft.AspNetCore.Authentication.OpenIdConnect;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.AspNetCore.WebUtilities;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using Microsoft.Extensions.Primitives;
using Microsoft.IdentityModel.Protocols.OpenIdConnect;
using Microsoft.IdentityModel.Tokens;
using ProjectTemplate.Web.Authentication.Options;
using ProjectTemplate.Web.Authentication.Providers.GitHub;
using ProjectTemplate.Web.Authentication.Providers.OpenIdConnect;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;
using TemplateOpenIdConnectOptions = ProjectTemplate.Web.Authentication.Providers.OpenIdConnect.OpenIdConnectAuthenticationOptions;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Exercises the native remote authentication handlers without contacting an external identity provider.
/// </summary>
public sealed class ExternalProtocolBoundaryTests
{
    private const string _issuer = "https://identity.example.test";
    private const string _clientId = "ncat-protocol-test";
    private const string _oidcScheme = "ProtocolOidc";
    private const string _oauthScheme = "ProtocolGitHub";

    [Theory]
    [InlineData(null)]
    [InlineData(0)]
    [InlineData(120)]
    public void MaxAge_MapsToNativeOptionsAndDoesNotSaveTokens(int? seconds)
    {
        ServiceCollection services = new();
        services.AddLogging();
        services.AddAuthentication().AddOpenIdConnectAuthentication(CreateOidcOptions(seconds));
        using ServiceProvider provider = services.BuildServiceProvider();
        OpenIdConnectOptions options = provider.GetRequiredService<IOptionsMonitor<OpenIdConnectOptions>>().Get(_oidcScheme);
        Assert.Equal(seconds.HasValue ? TimeSpan.FromSeconds(seconds.Value) : null, options.MaxAge);
        Assert.False(options.SaveTokens);
    }

    [Fact]
    public void NegativeMaxAge_IsRejectedByApplicationOptionsValidator()
    {
        ApplicationAuthenticationOptions options = new();
        options.Providers.OpenIdConnect.Enabled = true;
        options.Providers.OpenIdConnect.MaxAgeSeconds = -1;
        ValidateOptionsResult result = new ApplicationAuthenticationOptionsValidator(null).Validate(null, options);
        Assert.True(result.Failed);
        Assert.NotNull(result.Failures);
        Assert.Contains(result.Failures, failure => failure.Contains("MaxAgeSeconds", StringComparison.Ordinal));
    }

    [Theory]
    [InlineData("fresh", true)]
    [InlineData("within-skew", true)]
    [InlineData("future-within-skew", true)]
    [InlineData("missing", false)]
    [InlineData("stale", false)]
    [InlineData("future", false)]
    [InlineData("malformed", false)]
    [InlineData("numeric-string", false)]
    [InlineData("fractional", false)]
    [InlineData("negative", false)]
    [InlineData("wrong-nonce", false)]
    [InlineData("wrong-state", false)]
    [InlineData("missing-correlation", false)]
    [InlineData("no-max-age", true)]
    public async Task OidcFormPost_RequiresValidTransactionAndFreshAuthentication(string scenario, bool accepted)
    {
        using var rsa = RSA.Create(2048);
        RsaSecurityKey signingKey = new(rsa) { KeyId = "ncat-test-key" };
        using ApplicationWebApplicationFactory baseline = CreateFactory();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.ConfigureServices(services =>
        {
            services.AddAuthentication().AddOpenIdConnectAuthentication(CreateOidcOptions(scenario == "no-max-age" ? null : 120));
            services.Configure<OpenIdConnectOptions>(_oidcScheme, options =>
            {
                // Exercise the real form-post callback with a locally signed ID token. Production keeps code flow.
                options.ResponseType = OpenIdConnectResponseType.IdToken;
                options.ResponseMode = OpenIdConnectResponseMode.FormPost;
                OpenIdConnectConfiguration configuration = new()
                {
                    Issuer = _issuer,
                    AuthorizationEndpoint = _issuer + "/authorize"
                };
                configuration.SigningKeys.Add(signingKey);
                options.Configuration = configuration;
                options.TokenValidationParameters.ClockSkew = TimeSpan.FromSeconds(30);
                options.Events.OnRemoteFailure = context =>
                {
                    context.HandleResponse();
                    context.Response.StatusCode = StatusCodes.Status400BadRequest;
                    return Task.CompletedTask;
                };
            });
        }));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage challenge = await client.GetAsync(
            "/External/Challenge?provider=" + _oidcScheme + "&returnUrl=%2Ftest%2Fauthentication%2Fprotected",
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.Found, challenge.StatusCode);
        Assert.NotNull(challenge.Headers.Location);
        Assert.Equal(_issuer, challenge.Headers.Location.GetLeftPart(UriPartial.Authority));
        Dictionary<string, StringValues> query = QueryHelpers.ParseQuery(challenge.Headers.Location.Query);
        Assert.Equal("form_post", query["response_mode"].ToString());
        if (scenario == "no-max-age")
        {
            Assert.False(query.ContainsKey("max_age"));
        }
        else
        {
            Assert.Equal("120", query["max_age"].ToString());
        }
        string state = query["state"].ToString();
        string nonce = query["nonce"].ToString();
        Assert.NotEmpty(state);
        Assert.NotEmpty(nonce);
        Assert.Contains(challenge.Headers.GetValues("Set-Cookie"), cookie => cookie.Contains(".AspNetCore.Correlation.", StringComparison.Ordinal));
        Assert.Contains(challenge.Headers.GetValues("Set-Cookie"), cookie => cookie.Contains(".AspNetCore.OpenIdConnect.Nonce.", StringComparison.Ordinal));

        DateTimeOffset now = DateTimeOffset.UtcNow;
        List<Claim> claims =
        [
            new Claim("sub", "protocol-test-user"),
            new Claim("nonce", scenario == "wrong-nonce" ? "incorrect" : nonce),
            new Claim("iat", now.ToUnixTimeSeconds().ToString(CultureInfo.InvariantCulture), ClaimValueTypes.Integer64)
        ];
        if (scenario is not ("missing" or "no-max-age"))
        {
            long age = scenario switch
            {
                "within-skew" => 135,
                "future-within-skew" => -15,
                "stale" => 300,
                "future" => -120,
                _ => 10
            };
            claims.Add(scenario switch
            {
                "malformed" => new Claim("auth_time", "not-a-number"),
                "numeric-string" => new Claim("auth_time", (now.ToUnixTimeSeconds() - age).ToString(CultureInfo.InvariantCulture)),
                "fractional" => new Claim("auth_time", (now.ToUnixTimeSeconds() - age + 0.5).ToString(CultureInfo.InvariantCulture), ClaimValueTypes.Double),
                "negative" => new Claim("auth_time", "-1", ClaimValueTypes.Integer64),
                _ => new Claim("auth_time", (now.ToUnixTimeSeconds() - age).ToString(CultureInfo.InvariantCulture), ClaimValueTypes.Integer64)
            });
        }
        JwtSecurityToken token = new(_issuer, _clientId, claims, now.AddMinutes(-1).UtcDateTime,
            now.AddMinutes(5).UtcDateTime, new SigningCredentials(signingKey, SecurityAlgorithms.RsaSha256));
        string encodedToken = new JwtSecurityTokenHandler().WriteToken(token);
        using HttpRequestMessage callback = new(HttpMethod.Post, "/signin-protocol-oidc");
        callback.Headers.Add("Origin", _issuer);
        callback.Headers.Add("Sec-Fetch-Site", "cross-site");
        callback.Content = new FormUrlEncodedContent(new Dictionary<string, string>
        {
            ["state"] = scenario == "wrong-state" ? "invalid-state" : state,
            ["id_token"] = encodedToken
        });
        using HttpClient freshClient = factory.CreateHttpsClient();
        HttpClient callbackClient = scenario == "missing-correlation" ? freshClient : client;
        using HttpResponseMessage response = await callbackClient.SendAsync(callback, TestContext.Current.CancellationToken);

        if (!accepted && response.StatusCode != HttpStatusCode.BadRequest)
        {
            Assert.Fail(
                $"Scenario: {scenario}\n" +
                $"Status: {response.StatusCode}\n" +
                $"Location: {response.Headers.Location}\n" +
                $"Assembly: {typeof(OpenIdConnectHandler).Assembly.FullName}\n" +
                $"Path: {typeof(OpenIdConnectHandler).Assembly.Location}\n" +
                $"MaxAgeValidationDisabled: " +
                $"{AppContext.TryGetSwitch(
                    "Microsoft.AspNetCore.Authentication.OpenIdConnect.DisableMaxAgeValidation",
                    out bool disabled) && disabled}");
        }

        Assert.Equal(accepted ? HttpStatusCode.Found : HttpStatusCode.BadRequest, response.StatusCode);
        using HttpResponseMessage protectedResponse = await callbackClient.GetAsync(
            "/test/authentication/protected", TestContext.Current.CancellationToken);
        Assert.Equal(accepted ? HttpStatusCode.OK : HttpStatusCode.Unauthorized, protectedResponse.StatusCode);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task OAuthCallback_WithoutValidStateOrCorrelation_DoesNotSignIn(bool validState)
    {
        using ApplicationWebApplicationFactory baseline = CreateFactory();
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.ConfigureServices(services =>
        {
            services.AddAuthentication().AddGitHubAuthentication(new ApplicationExternalAuthenticationProviderOptions
            {
                Enabled = true,
                Scheme = _oauthScheme,
                DisplayName = "Protocol GitHub",
                ClientId = _clientId,
                ClientSecret = "test-only-placeholder",
                CallbackPath = "/signin-protocol-github"
            });
            services.Configure<AspNet.Security.OAuth.GitHub.GitHubAuthenticationOptions>(_oauthScheme, options =>
                // No network exchange is expected on these failure paths.
                options.Events.OnRemoteFailure = context =>
                {
                    context.HandleResponse();
                    context.Response.StatusCode = StatusCodes.Status400BadRequest;
                    return Task.CompletedTask;
                });
        }));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage challenge = await client.GetAsync(
            "/External/Challenge?provider=" + _oauthScheme + "&returnUrl=%2F", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.Found, challenge.StatusCode);
        Assert.NotNull(challenge.Headers.Location);
        string state = QueryHelpers.ParseQuery(challenge.Headers.Location.Query)["state"].ToString();
        Assert.NotEmpty(state);
        using HttpClient freshClient = factory.CreateHttpsClient();
        using HttpResponseMessage response = await freshClient.GetAsync(
            "/signin-protocol-github?code=invalid&state=" + Uri.EscapeDataString(validState ? state : "invalid"),
            TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.BadRequest, response.StatusCode);
        using HttpResponseMessage protectedResponse = await freshClient.GetAsync(
            "/test/authentication/protected", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.Unauthorized, protectedResponse.StatusCode);
    }

    private static TemplateOpenIdConnectOptions CreateOidcOptions(int? seconds)
    {
        return new TemplateOpenIdConnectOptions
        {
            Enabled = true,
            Scheme = _oidcScheme,
            DisplayName = "Protocol OIDC",
            Authority = _issuer,
            ClientId = _clientId,
            CallbackPath = "/signin-protocol-oidc",
            MaxAgeSeconds = seconds
        };
    }

    private static ApplicationWebApplicationFactory CreateFactory()
    {
        return ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(new Dictionary<string, string?>
        {
            ["ProjectTemplate:Authentication:Enabled"] = "true",
            ["ProjectTemplate:Authentication:Cookie:Enabled"] = "true"
        });
    }
}
