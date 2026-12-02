using System.Net;
using System.Text.Json;
using Microsoft.AspNetCore.Hosting;
using Microsoft.AspNetCore.Mvc.Testing;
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
}
