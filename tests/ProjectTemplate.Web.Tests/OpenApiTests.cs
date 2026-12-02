using System.Net;
using System.Security.Claims;
using System.Text.Json;
using Microsoft.AspNetCore.Authentication;
using Microsoft.AspNetCore.Authentication.Cookies;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Http;
using Microsoft.AspNetCore.Mvc.Testing;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using ProjectTemplate.Web.Authentication.Options;
using ProjectTemplate.Web.Options;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

public sealed class OpenApiTests
{
    [Theory]
    [InlineData("v1", "1.0", "v1", false)]
    [InlineData("v0.9", "0.9", "v0.9", true)]
    public async Task DevelopmentDocument_DescribesVersionedApi(
        string documentName, string version, string routeVersion, bool deprecated)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?> { ["ProjectTemplate:OpenApi:Enabled"] = "true" });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(
            $"/openapi/{documentName}.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        JsonElement root = document.RootElement;
        Assert.StartsWith("3.1.", root.GetProperty("openapi").GetString(), StringComparison.Ordinal);
        Assert.Equal(version, root.GetProperty("info").GetProperty("version").GetString());
        JsonElement paths = root.GetProperty("paths");
        JsonElement operation = paths.GetProperty($"/api/{routeVersion}/application-information").GetProperty("get");
        Assert.Equal(deprecated, operation.TryGetProperty("deprecated", out JsonElement value) && value.GetBoolean());
        Assert.True(operation.GetProperty("responses").TryGetProperty("200", out _));
        Assert.True(paths.TryGetProperty("/api/application-information", out _));
        Assert.False(paths.TryGetProperty("/health", out _));
        Assert.False(paths.TryGetProperty(deprecated ? "/api/v1/application-information" : "/api/v0.9/application-information", out _));
        JsonElement headerOperation = paths.GetProperty("/api/application-information").GetProperty("get");
        Assert.NotEqual(operation.GetProperty("operationId").GetString(), headerOperation.GetProperty("operationId").GetString());
        AssertVersionHeader(operation, "X-API-Version", version, false);
        AssertVersionHeader(headerOperation, "X-API-Version", version, deprecated);
        JsonElement success = operation.GetProperty("responses").GetProperty("200");
        JsonElement headers = success.GetProperty("headers");
        Assert.True(headers.TryGetProperty("api-supported-versions", out _));
        Assert.True(headers.TryGetProperty("api-deprecated-versions", out _));
        Assert.Equal(deprecated, headers.TryGetProperty("Deprecation", out _));
        Assert.Equal(deprecated, headers.TryGetProperty("Link", out _));
        Assert.False(headers.TryGetProperty("Sunset", out _));
        Assert.False(operation.TryGetProperty("security", out JsonElement security) && security.GetArrayLength() > 0);

        JsonElement schema = success.GetProperty("content").GetProperty("application/json").GetProperty("schema");
        if (schema.TryGetProperty("$ref", out JsonElement reference))
        {
            string schemaName = reference.GetString()!.Split('/')[^1];
            schema = root.GetProperty("components").GetProperty("schemas").GetProperty(schemaName);
        }
        JsonElement properties = schema.GetProperty("properties");
        foreach (string property in new[] { "applicationName", "apiVersion", "message" })
        {
            Assert.Equal("string", properties.GetProperty(property).GetProperty("type").GetString());
        }

        await ExportDocumentAsync(documentName, "anonymous", root);
    }

    [Theory]
    [InlineData("v1", "1.0", false)]
    [InlineData("v0.9", "0.9", true)]
    public async Task Document_ReflectsConfiguredHeaderAndSunset(string documentName, string version, bool deprecated)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:ApiVersioning:HeaderName"] = "X-Contract-Version",
                ["ProjectTemplate:ApiVersioning:AssumeDefaultVersionWhenUnspecified"] = "false",
                ["ProjectTemplate:ApiVersioning:ReportApiVersions"] = "false",
                ["ProjectTemplate:ApiVersioning:DeprecatedVersionSunset"] = "2099-06-30T23:59:59+00:00"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(
            $"/openapi/{documentName}.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        JsonElement operation = document.RootElement.GetProperty("paths").GetProperty("/api/application-information").GetProperty("get");
        AssertVersionHeader(operation, "X-Contract-Version", version, true);
        JsonElement success = operation.GetProperty("responses").GetProperty("200");
        bool hasHeaders = success.TryGetProperty("headers", out JsonElement headers);
        Assert.False(hasHeaders && headers.TryGetProperty("api-supported-versions", out _));
        Assert.False(hasHeaders && headers.TryGetProperty("api-deprecated-versions", out _));
        Assert.Equal(deprecated, hasHeaders && headers.TryGetProperty("Sunset", out _));

        using HttpRequestMessage request = new(HttpMethod.Get, "/api/application-information");
        request.Headers.Add("X-Contract-Version", version);
        using HttpResponseMessage actual = await client.SendAsync(request, TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, actual.StatusCode);
        Assert.Equal(deprecated, actual.Headers.Contains("Sunset"));
        Assert.False(actual.Headers.Contains("api-supported-versions"));
    }

    [Theory]
    [InlineData("v1")]
    [InlineData("v0.9")]
    public async Task Document_DescribesActualCookieAuthentication(string documentName)
    {
        using var baseline = new ApplicationWebApplicationFactory(new Dictionary<string, string?>
        {
            ["ProjectTemplate:OpenApi:Enabled"] = "true",
            ["ProjectTemplate:Authentication:Enabled"] = "true",
            ["ProjectTemplate:Authentication:Cookie:Enabled"] = "true",
            ["ProjectTemplate:Authorization:RequireAuthenticatedUserByDefault"] = "true"
        });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        CookieAuthenticationOptions options = factory.Services.GetRequiredService<IOptionsMonitor<CookieAuthenticationOptions>>()
            .Get(CookieAuthenticationDefaults.AuthenticationScheme);
        var identity = new ClaimsIdentity([new Claim(ClaimTypes.NameIdentifier, "openapi-contract-test")], CookieAuthenticationDefaults.AuthenticationScheme);
        var ticket = new AuthenticationTicket(new ClaimsPrincipal(identity), CookieAuthenticationDefaults.AuthenticationScheme);
        using HttpRequestMessage request = new(HttpMethod.Get, $"/openapi/{documentName}.json");
        request.Headers.Add("Cookie", $"{options.Cookie.Name}={options.TicketDataFormat.Protect(ticket)}");
        using HttpResponseMessage response = await client.SendAsync(request, TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        JsonElement root = document.RootElement;
        JsonElement scheme = root.GetProperty("components").GetProperty("securitySchemes").GetProperty("applicationCookie");
        Assert.Equal("apiKey", scheme.GetProperty("type").GetString());
        Assert.Equal("cookie", scheme.GetProperty("in").GetString());
        Assert.Equal(options.Cookie.Name, scheme.GetProperty("name").GetString());
        JsonElement operation = root.GetProperty("paths").GetProperty("/api/application-information").GetProperty("get");
        Assert.Equal(0, operation.GetProperty("security")[0].GetProperty("applicationCookie").GetArrayLength());
        Assert.True(operation.GetProperty("responses").TryGetProperty("401", out _));
        await ExportDocumentAsync(documentName, "cookie", root);
    }

    private static void AssertVersionHeader(JsonElement operation, string name, string version, bool required)
    {
        JsonElement parameter = Assert.Single(operation.GetProperty("parameters").EnumerateArray(),
            item => item.GetProperty("in").GetString() == "header" && item.GetProperty("name").GetString() == name);
        Assert.Equal(required, parameter.TryGetProperty("required", out JsonElement value) && value.GetBoolean());
        Assert.Equal(version, parameter.GetProperty("schema").GetProperty("enum")[0].GetString());
    }

    private static async Task ExportDocumentAsync(string documentName, string posture, JsonElement root)
    {
        string? directory = Environment.GetEnvironmentVariable("NCAT_OPENAPI_CONTRACT_EXPORT");
        if (string.IsNullOrWhiteSpace(directory))
        {
            return;
        }

        Directory.CreateDirectory(directory);
        await File.WriteAllTextAsync(Path.Combine(directory, $"{posture}-{documentName}.json"),
            root.GetRawText(), TestContext.Current.CancellationToken);
    }

    [Fact]
    public async Task NonDevelopmentDocument_RequiresAuthorizationEvenWithoutFallbackPolicy()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:Authentication:Enabled"] = "true",
                ["ProjectTemplate:Authentication:Cookie:Enabled"] = "true"
            });
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(
            "/openapi/v1.json", TestContext.Current.CancellationToken);
        Assert.Contains(response.StatusCode, new[]
        {
            HttpStatusCode.Redirect, HttpStatusCode.Unauthorized, HttpStatusCode.Forbidden
        });
    }

    [Fact]
    public async Task DisabledDocument_IsNotExposed()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?> { ["ProjectTemplate:OpenApi:Enabled"] = "false" });
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(
            "/openapi/v1.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Theory]
    [InlineData("Testing")]
    [InlineData("Staging")]
    [InlineData("Production")]
    public async Task NonDevelopmentDefault_DoesNotExposeDocuments(string environment)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?> { ["ProjectTemplate:Authentication:Enabled"] = "false" });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment(environment));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(
            "/openapi/v1.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public async Task DevelopmentDefault_AllowsDocumentsWithAuthenticationDisabled()
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?> { ["ProjectTemplate:Authentication:Enabled"] = "false" });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(
            "/openapi/v1.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        using var document = JsonDocument.Parse(await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        Assert.StartsWith("3.1.", document.RootElement.GetProperty("openapi").GetString(), StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("Staging")]
    [InlineData("Production")]
    public void NonDevelopmentExposure_RejectsDisabledAuthentication(string environment)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:Authentication:Enabled"] = "false"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment(environment));
        Exception? exception = Record.Exception(() =>
        {
            _ = factory.Services.GetRequiredService<IOptions<ApplicationOpenApiOptions>>().Value;
        });
        Assert.NotNull(exception);
        OptionsValidationException validation = Assert.IsType<OptionsValidationException>(exception.GetBaseException());
        Assert.Contains("OpenAPI exposure outside Development requires enabled application authentication.", validation.Failures);
    }

    [Theory]
    [InlineData("v1", "anonymous")]
    [InlineData("v1", "member")]
    [InlineData("v1", "administrator")]
    [InlineData("v0.9", "anonymous")]
    [InlineData("v0.9", "member")]
    [InlineData("v0.9", "administrator")]
    public async Task ProductionDocument_EnforcesAdministratorPolicy(string documentName, string caller)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:Authentication:Enabled"] = "true",
                ["ProjectTemplate:Authentication:Cookie:Enabled"] = "true"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Production"));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpRequestMessage request = new(HttpMethod.Get, $"/openapi/{documentName}.json");
        if (caller != "anonymous")
        {
            CookieAuthenticationOptions cookie = factory.Services.GetRequiredService<IOptionsMonitor<CookieAuthenticationOptions>>()
                .Get(CookieAuthenticationDefaults.AuthenticationScheme);
            ApplicationAuthorizationOptions authorization = factory.Services
                .GetRequiredService<IOptions<ApplicationAuthorizationOptions>>().Value;
            string role = caller == "administrator" ? authorization.AdministratorRoles[0] : "openapi-contract-nonadministrator";
            var identity = new ClaimsIdentity(
                [new Claim(ClaimTypes.NameIdentifier, "openapi-security-test"), new Claim(authorization.RoleClaimType, role)],
                CookieAuthenticationDefaults.AuthenticationScheme);
            var ticket = new AuthenticationTicket(new ClaimsPrincipal(identity), CookieAuthenticationDefaults.AuthenticationScheme);
            request.Headers.Add("Cookie", $"{cookie.Cookie.Name}={cookie.TicketDataFormat.Protect(ticket)}");
        }

        using HttpResponseMessage response = await client.SendAsync(request, TestContext.Current.CancellationToken);
        string body = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);
        if (caller == "administrator")
        {
            Assert.Equal(HttpStatusCode.OK, response.StatusCode);
            using var document = JsonDocument.Parse(body);
            Assert.StartsWith("3.1.", document.RootElement.GetProperty("openapi").GetString(), StringComparison.Ordinal);
            Assert.Equal("nosniff", Assert.Single(response.Headers.GetValues("X-Content-Type-Options")));
            Assert.True(response.Headers.Contains("Content-Security-Policy"));
        }
        else
        {
            if (caller == "anonymous")
            {
                Assert.Contains(response.StatusCode, new[] { HttpStatusCode.Unauthorized, HttpStatusCode.Redirect });
            }
            else
            {
                Assert.Contains(response.StatusCode, new[] { HttpStatusCode.Forbidden, HttpStatusCode.Redirect });
            }
            Assert.DoesNotContain("\"openapi\"", body, StringComparison.Ordinal);
        }
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task ForwardedRequest_DoesNotAdvertiseRequestDerivedServers(bool trusted)
    {
        const string secret = "phase3-secret-not-for-export";
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:Authentication:Enabled"] = "false",
                ["ProjectTemplate:Authentication:Providers:GitHub:ClientSecret"] = secret,
                ["ProjectTemplate:ForwardedHeaders:ClearKnownNetworksAndProxies"] = "true",
                ["ProjectTemplate:ForwardedHeaders:KnownProxies:0"] = "203.0.113.10",
                ["ProjectTemplate:ForwardedHeaders:Headers:0"] = "XForwardedFor",
                ["ProjectTemplate:ForwardedHeaders:Headers:1"] = "XForwardedProto",
                ["ProjectTemplate:ForwardedHeaders:Headers:2"] = "XForwardedHost",
                ["ProjectTemplate:ForwardedHeaders:Headers:3"] = "XForwardedPrefix",
                ["ProjectTemplate:ForwardedHeaders:AllowedHosts:0"] = "public.example.test"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        HttpContext result = await factory.Server.SendAsync(context =>
        {
            context.Connection.RemoteIpAddress = IPAddress.Parse(trusted ? "203.0.113.10" : "203.0.113.99");
            context.Request.Method = HttpMethods.Get;
            context.Request.Scheme = trusted ? "http" : "https";
            context.Request.Host = new("origin.example.test");
            context.Request.Path = "/openapi/v0.9.json";
            context.Request.Headers["X-Forwarded-For"] = "198.51.100.20";
            context.Request.Headers["X-Forwarded-Proto"] = trusted ? "https" : "http";
            context.Request.Headers["X-Forwarded-Host"] = "public.example.test";
            context.Request.Headers["X-Forwarded-Prefix"] = "/gateway";
        }, TestContext.Current.CancellationToken);
        Assert.Equal(StatusCodes.Status200OK, result.Response.StatusCode);
        Assert.Equal("https", result.Request.Scheme);
        Assert.Equal(trusted ? "public.example.test" : "origin.example.test", result.Request.Host.Value);
        Assert.Equal(trusted ? "/gateway" : string.Empty, result.Request.PathBase.Value ?? string.Empty);
        using Stream body = result.Response.Body;
        using JsonDocument document = await JsonDocument.ParseAsync(body, cancellationToken: TestContext.Current.CancellationToken);
        JsonElement root = document.RootElement;
        Assert.False(root.TryGetProperty("servers", out JsonElement servers) && servers.GetArrayLength() > 0);
        Assert.True(root.GetProperty("paths").TryGetProperty("/api/v0.9/application-information", out _));
        Assert.DoesNotContain("public.example.test", root.GetRawText(), StringComparison.Ordinal);
        Assert.DoesNotContain("origin.example.test", root.GetRawText(), StringComparison.Ordinal);
        Assert.DoesNotContain(secret, root.GetRawText(), StringComparison.Ordinal);
    }

    [Theory]
    [InlineData("v1")]
    [InlineData("v0.9")]
    public async Task Document_RespectsGlobalRateLimit(string documentName)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:Authentication:Enabled"] = "false",
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:RateLimiting:Enabled"] = "true",
                ["ProjectTemplate:RateLimiting:UseGlobalLimiter"] = "true",
                ["ProjectTemplate:RateLimiting:UseSharedUnknownClientPartition"] = "true",
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:PermitLimit"] = "1",
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:WindowSeconds"] = "60",
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:QueueLimit"] = "0"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        client.DefaultRequestHeaders.Accept.ParseAdd("application/json");
        using HttpResponseMessage first = await client.GetAsync($"/openapi/{documentName}.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, first.StatusCode);
        using var document = JsonDocument.Parse(await first.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        JsonElement rejection = document.RootElement.GetProperty("paths").GetProperty("/api/application-information")
            .GetProperty("get").GetProperty("responses").GetProperty("429");
        Assert.True(rejection.GetProperty("headers").TryGetProperty("Retry-After", out _));
        JsonElement schema = rejection.GetProperty("content").GetProperty("application/problem+json").GetProperty("schema");
        Assert.Equal("integer", schema.GetProperty("properties").GetProperty("status").GetProperty("type").GetString());
        using HttpResponseMessage rejected = await client.GetAsync($"/openapi/{documentName}.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.TooManyRequests, rejected.StatusCode);
        Assert.NotNull(rejected.Headers.RetryAfter);
        Assert.Equal("application/problem+json", rejected.Content.Headers.ContentType?.MediaType);
        using var error = JsonDocument.Parse(await rejected.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        Assert.Equal(429, error.RootElement.GetProperty("status").GetInt32());
        Assert.True(error.RootElement.TryGetProperty("requestId", out _));
        Assert.False(error.RootElement.TryGetProperty("openapi", out _));
    }

    [Theory]
    [InlineData(true)]
    [InlineData(false)]
    public async Task ApiRateLimitContract_MatchesConfiguredRuntime(bool enabled)
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:Authentication:Enabled"] = "false",
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["ProjectTemplate:RateLimiting:Enabled"] = "true",
                ["ProjectTemplate:RateLimiting:UseGlobalLimiter"] = enabled ? "true" : "false",
                ["ProjectTemplate:RateLimiting:UseSharedUnknownClientPartition"] = "true",
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:PermitLimit"] = "2",
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:WindowSeconds"] = "60",
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:QueueLimit"] = "0"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        client.DefaultRequestHeaders.Accept.ParseAdd("application/json");
        using HttpResponseMessage contract = await client.GetAsync("/openapi/v1.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, contract.StatusCode);
        using var document = JsonDocument.Parse(await contract.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
        JsonElement responses = document.RootElement.GetProperty("paths").GetProperty("/api/v1/application-information")
            .GetProperty("get").GetProperty("responses");
        Assert.Equal(enabled, responses.TryGetProperty("429", out _));
        using HttpResponseMessage first = await client.GetAsync("/api/v1/application-information", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, first.StatusCode);
        using HttpResponseMessage second = await client.GetAsync("/api/v1/application-information", TestContext.Current.CancellationToken);
        Assert.Equal(enabled ? HttpStatusCode.TooManyRequests : HttpStatusCode.OK, second.StatusCode);
        if (enabled)
        {
            Assert.Equal("application/problem+json", second.Content.Headers.ContentType?.MediaType);
            using var error = JsonDocument.Parse(await second.Content.ReadAsStringAsync(TestContext.Current.CancellationToken));
            Assert.Equal(429, error.RootElement.GetProperty("status").GetInt32());
        }
    }

    [Fact]
    public async Task Document_RejectsHostOutsideConfiguredAllowList()
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:Authentication:Enabled"] = "false",
                ["ProjectTemplate:OpenApi:Enabled"] = "true",
                ["AllowedHosts"] = "localhost"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder => builder.UseEnvironment("Development"));
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage allowed = await client.GetAsync("/openapi/v1.json", TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.OK, allowed.StatusCode);
        using HttpRequestMessage request = new(HttpMethod.Get, "/openapi/v1.json");
        request.Headers.Host = "untrusted.example.test";
        using HttpResponseMessage rejected = await client.SendAsync(request, TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.BadRequest, rejected.StatusCode);
        Assert.DoesNotContain("\"openapi\"", await rejected.Content.ReadAsStringAsync(TestContext.Current.CancellationToken), StringComparison.Ordinal);
    }

    [Fact]
    public async Task Document_HttpRequestRedirectsToHttps()
    {
        using var baseline = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(
            new Dictionary<string, string?>
            {
                ["ProjectTemplate:Authentication:Enabled"] = "false",
                ["ProjectTemplate:OpenApi:Enabled"] = "true"
            });
        using WebApplicationFactory<Program> factory = baseline.WithWebHostBuilder(builder =>
        {
            builder.UseEnvironment("Development");
            builder.ConfigureServices(services => services.Configure<Microsoft.AspNetCore.HttpsPolicy.HttpsRedirectionOptions>(options => options.HttpsPort = 443));
        });
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync(new Uri("http://localhost/openapi/v1.json"), TestContext.Current.CancellationToken);
        Assert.Equal(HttpStatusCode.TemporaryRedirect, response.StatusCode);
        Assert.Equal("https://localhost/openapi/v1.json", response.Headers.Location?.AbsoluteUri);
        Assert.DoesNotContain("\"openapi\"", await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken), StringComparison.Ordinal);
    }

    [Fact]
    public async Task DeprecatedApi_WithPathBase_AdvertisesPrefixedSuccessor()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        HttpContext result = await factory.Server.SendAsync(context =>
        {
            context.Request.Method = HttpMethods.Get;
            context.Request.Scheme = "https";
            context.Request.Host = new("localhost");
            context.Request.PathBase = "/gateway";
            context.Request.Path = "/api/v0.9/application-information";
        }, TestContext.Current.CancellationToken);
        using Stream body = result.Response.Body;
        Assert.Equal(StatusCodes.Status200OK, result.Response.StatusCode);
        Assert.Equal("</gateway/api/v1/application-information>; rel=\"successor-version\"", result.Response.Headers.Link.ToString());
    }
}
