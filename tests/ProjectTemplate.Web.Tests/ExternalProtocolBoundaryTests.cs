using System.Globalization;
using System.IdentityModel.Tokens.Jwt;
using System.Net;
using System.Reflection;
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
    public Task OidcFormPost_RequiresValidTransactionAndFreshAuthentication(string scenario, bool accepted)
    {
        return AssertOidcFormPostAsync(scenario, accepted);
    }

    [Theory]
    [InlineData("callback", "fresh", true)]
    [InlineData("callback", "stale", false)]
    [InlineData("callback", "missing", false)]
    [InlineData("events-instance", "fresh", true)]
    [InlineData("events-instance", "stale", false)]
    [InlineData("events-subclass", "fresh", true)]
    [InlineData("events-subclass", "stale", false)]
    public async Task OidcFormPost_CustomizedEventsKeepFreshnessCheck(string customization, string scenario, bool accepted)
    {
        int redirects = 0;
        int validations = 0;
        Task CountRedirect(RedirectContext context)
        {
            redirects++;
            return Task.CompletedTask;
        }

        Task CountValidation(TokenValidatedContext context)
        {
            validations++;
            return Task.CompletedTask;
        }

        await AssertOidcFormPostAsync(scenario, accepted, options =>
        {
            options.Events = customization switch
            {
                "events-instance" => new OpenIdConnectEvents(),
                "events-subclass" => new OverridingEvents(CountRedirect, CountValidation),
                _ => options.Events
            };
            if (customization != "events-subclass")
            {
                options.Events.OnRedirectToIdentityProvider = CountRedirect;
                options.Events.OnTokenValidated = CountValidation;
            }
        });

        Assert.Equal(1, redirects);
        Assert.Equal(accepted ? 1 : 0, validations);
    }

    [Theory]
    [InlineData("fresh", true)]
    [InlineData("stale", false)]
    public Task OidcFormPost_EnforcesMaxAgeSetByApplicationRedirectEvent(string scenario, bool accepted)
    {
        return AssertOidcFormPostAsync(scenario, accepted, options =>
        {
            options.MaxAge = null;
            options.Events.OnRedirectToIdentityProvider = context =>
            {
                context.ProtocolMessage.MaxAge = "120";
                return Task.CompletedTask;
            };
        });
    }

    [Theory]
    [InlineData(null)]
    [InlineData("121")]
    public Task OidcRedirect_RejectsWeakenedMaxAge(string? replacement)
    {
        return AssertOidcFormPostAsync(
            "fresh", false, options => SetMaxAgeOnRedirect(options, replacement), challengeRejected: true);
    }

    [Theory]
    [InlineData("120", "fresh", true)]
    [InlineData("60", "fresh", true)]
    [InlineData("60", "within-skew", false)]
    public Task OidcRedirect_AllowsUnchangedOrShorterMaxAge(string replacement, string scenario, bool accepted)
    {
        return AssertOidcFormPostAsync(
            scenario, accepted, options => SetMaxAgeOnRedirect(options, replacement), expectedMaxAge: replacement);
    }

    [Theory]
    [InlineData("events-type", 120, false)]
    [InlineData("post-configure", 120, false)]
    [InlineData("events-type", null, true)]
    [InlineData("post-configure", null, true)]
    public void OidcOptions_RejectBypassedFreshnessCheckOnlyWhenMaxAgeIsSet(string bypass, int? seconds, bool accepted)
    {
        ServiceCollection services = new();
        services.AddLogging();
        services.AddAuthentication().AddOpenIdConnectAuthentication(CreateOidcOptions(seconds));
        services.PostConfigure<OpenIdConnectOptions>(_oidcScheme, options =>
        {
            if (bypass == "events-type")
            {
                options.EventsType = typeof(OpenIdConnectEvents);
            }
            else
            {
                options.Events = new OpenIdConnectEvents();
            }
        });
        using ServiceProvider provider = services.BuildServiceProvider();
        IOptionsMonitor<OpenIdConnectOptions> monitor = provider.GetRequiredService<IOptionsMonitor<OpenIdConnectOptions>>();

        if (accepted)
        {
            Assert.NotNull(monitor.Get(_oidcScheme));
            return;
        }

        OptionsValidationException exception = Assert.Throws<OptionsValidationException>(() => monitor.Get(_oidcScheme));
        Assert.Contains(_oidcScheme, exception.Message, StringComparison.Ordinal);
    }

    [Fact]
    public void OidcFreshness_LeavesOtherSchemesUnchanged()
    {
        ServiceCollection services = new();
        services.AddLogging();
        services.AddAuthentication()
            .AddOpenIdConnectAuthentication(CreateOidcOptions(120))
            .AddOpenIdConnect("OtherOidc", options =>
            {
                options.Authority = _issuer;
                options.ClientId = _clientId;
                options.MaxAge = TimeSpan.FromSeconds(120);
            });
        using ServiceProvider provider = services.BuildServiceProvider();
        IOptionsMonitor<OpenIdConnectOptions> monitor = provider.GetRequiredService<IOptionsMonitor<OpenIdConnectOptions>>();

        _ = Assert.IsType<OpenIdConnectFreshnessEvents>(monitor.Get(_oidcScheme).Events);
        _ = Assert.IsType<OpenIdConnectEvents>(monitor.Get("OtherOidc").Events);
    }

    private static void SetMaxAgeOnRedirect(OpenIdConnectOptions options, string? value)
    {
        options.Events.OnRedirectToIdentityProvider = context =>
        {
            context.ProtocolMessage.MaxAge = value;
            return Task.CompletedTask;
        };
    }

    /// <summary>
    /// Fails when a framework update adds an event that the freshness wrapper would silently drop.
    /// </summary>
    [Fact]
    public void OidcFreshnessEvents_OverrideEveryFrameworkEvent()
    {
        string[] missing =
        [
            .. typeof(OpenIdConnectFreshnessEvents)
                .GetMethods(BindingFlags.Instance | BindingFlags.Public)
                .Where(method => method.IsVirtual && !method.IsSpecialName && method.ReturnType == typeof(Task) &&
                    method.DeclaringType != typeof(OpenIdConnectFreshnessEvents))
                .Select(method => method.Name)
        ];

        Assert.Empty(missing);
    }

    /// <summary>
    /// Verifies that each event without a freshness check reaches the application's own handler.
    /// </summary>
    [Fact]
    public async Task OidcFreshnessEvents_PassOtherEventsToApplication()
    {
        string[] checkedEvents =
        [
            nameof(OpenIdConnectEvents.RedirectToIdentityProvider),
            nameof(OpenIdConnectEvents.PushAuthorization),
            nameof(OpenIdConnectEvents.TokenValidated)
        ];
        List<string> received = [];
        OpenIdConnectEvents inner = new()
        {
            OnAccessDenied = _ => Record(nameof(OpenIdConnectEvents.AccessDenied)),
            OnAuthenticationFailed = _ => Record(nameof(OpenIdConnectEvents.AuthenticationFailed)),
            OnAuthorizationCodeReceived = _ => Record(nameof(OpenIdConnectEvents.AuthorizationCodeReceived)),
            OnMessageReceived = _ => Record(nameof(OpenIdConnectEvents.MessageReceived)),
            OnRedirectToIdentityProviderForSignOut = _ => Record(nameof(OpenIdConnectEvents.RedirectToIdentityProviderForSignOut)),
            OnRemoteFailure = _ => Record(nameof(OpenIdConnectEvents.RemoteFailure)),
            OnRemoteSignOut = _ => Record(nameof(OpenIdConnectEvents.RemoteSignOut)),
            OnSignedOutCallbackRedirect = _ => Record(nameof(OpenIdConnectEvents.SignedOutCallbackRedirect)),
            OnTicketReceived = _ => Record(nameof(OpenIdConnectEvents.TicketReceived)),
            OnTokenResponseReceived = _ => Record(nameof(OpenIdConnectEvents.TokenResponseReceived)),
            OnUserInformationReceived = _ => Record(nameof(OpenIdConnectEvents.UserInformationReceived))
        };
        OpenIdConnectFreshnessEvents events = new(inner);
        MethodInfo[] passedThrough =
        [
            .. typeof(OpenIdConnectFreshnessEvents)
                .GetMethods(BindingFlags.Instance | BindingFlags.Public | BindingFlags.DeclaredOnly)
                .Where(method => !checkedEvents.Contains(method.Name))
        ];

        foreach (MethodInfo method in passedThrough)
        {
            await Assert.IsAssignableFrom<Task>(method.Invoke(events, [null]));
        }

        Assert.Equal(11, passedThrough.Length);
        Assert.Equal(passedThrough.Select(method => method.Name), received);

        Task Record(string name)
        {
            received.Add(name);
            return Task.CompletedTask;
        }
    }

    private static async Task AssertOidcFormPostAsync(
        string scenario,
        bool accepted,
        Action<OpenIdConnectOptions>? customize = null,
        string expectedMaxAge = "120",
        bool challengeRejected = false)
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
                customize?.Invoke(options);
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
        if (challengeRejected)
        {
            Assert.Equal(HttpStatusCode.InternalServerError, challenge.StatusCode);
            Assert.Null(challenge.Headers.Location);
            return;
        }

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
            Assert.Equal(expectedMaxAge, query["max_age"].ToString());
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

    private sealed class OverridingEvents(
        Func<RedirectContext, Task> redirect,
        Func<TokenValidatedContext, Task> validated) : OpenIdConnectEvents
    {
        public override Task RedirectToIdentityProvider(RedirectContext context)
        {
            return redirect(context);
        }

        public override Task TokenValidated(TokenValidatedContext context)
        {
            return validated(context);
        }
    }
}
