using System.Net;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using ProjectTemplate.Web.Options;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Provides integration tests for API versioning configuration and routing.
/// </summary>
public sealed class ApiVersioningTests
{
    [Fact]
    public async Task UrlSegmentVersionedEndpoint_ReturnsOk()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response =
            await client.GetAsync("/api/v1/application-information", TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.True(response.Headers.Contains("api-supported-versions"));
        Assert.True(response.Headers.Contains("api-deprecated-versions"));

        ApplicationInformationResponse? body =
            await response.Content.ReadFromJsonAsync<ApplicationInformationResponse>(
                cancellationToken: TestContext.Current.CancellationToken);

        Assert.NotNull(body);
        Assert.Equal("ProjectTemplate.Web", body.ApplicationName);
        Assert.Equal("1.0", body.ApiVersion);
    }

    [Theory]
    [InlineData("1.0", "1.0")]
    [InlineData("0.9", "0.9")]
    [InlineData(null, "1.0")]
    public async Task HeaderOrDefaultVersionedEndpoint_ReturnsNegotiatedVersion(
        string? requestedVersion,
        string expectedVersion)
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpRequestMessage request = new(HttpMethod.Get, "/api/application-information");
        if (requestedVersion is not null)
        {
            request.Headers.Add("X-API-Version", requestedVersion);
        }

        using HttpResponseMessage response =
            await client.SendAsync(request, TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Contains("1.0", response.Headers.GetValues("api-supported-versions"));
        Assert.Contains("0.9", response.Headers.GetValues("api-deprecated-versions"));
        Assert.Equal(expectedVersion == "0.9", response.Headers.Contains("Deprecation"));
        Assert.Equal(expectedVersion == "0.9", response.Headers.Contains("Link"));
        Assert.False(response.Headers.Contains("Sunset"));

        ApplicationInformationResponse? body =
            await response.Content.ReadFromJsonAsync<ApplicationInformationResponse>(
                cancellationToken: TestContext.Current.CancellationToken);

        Assert.NotNull(body);
        Assert.Equal("ProjectTemplate.Web", body.ApplicationName);
        Assert.Equal(expectedVersion, body.ApiVersion);
        Assert.Equal("API versioning foundation active.", body.Message);
    }

    [Fact]
    public async Task DeprecatedUrlSegmentVersion_ReturnsDeprecationHeaders()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response =
            await client.GetAsync("/api/v0.9/application-information", TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.True(response.Headers.Contains("api-deprecated-versions"));
        Assert.True(response.Headers.Contains("Deprecation"));
        Assert.True(response.Headers.Contains("Link"));

        // No Sunset date is configured by default, so no removal date is advertised. A template cannot supply a
        // meaningful one; see DeprecatedVersionSunsetHeaderTests for the configured case.
        Assert.False(response.Headers.Contains("Sunset"));

        ApplicationInformationResponse? body =
            await response.Content.ReadFromJsonAsync<ApplicationInformationResponse>(
                cancellationToken: TestContext.Current.CancellationToken);

        Assert.NotNull(body);
        Assert.Equal("0.9", body.ApiVersion);
    }

    [Fact]
    public async Task UnsupportedApiVersion_ReturnsNotFound()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response =
            await client.GetAsync("/api/v2/application-information", TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.NotFound, response.StatusCode);
    }

    [Fact]
    public void ApiVersioningOptions_AreBoundFromConfiguration()
    {
        using ApplicationWebApplicationFactory factory = CreateFactory(new Dictionary<string, string?>
        {
            ["ProjectTemplate:ApiVersioning:DefaultMajorVersion"] = "2",
            ["ProjectTemplate:ApiVersioning:DefaultMinorVersion"] = "1",
            ["ProjectTemplate:ApiVersioning:AssumeDefaultVersionWhenUnspecified"] = "false",
            ["ProjectTemplate:ApiVersioning:ReportApiVersions"] = "false",
            ["ProjectTemplate:ApiVersioning:EnableUrlSegmentVersioning"] = "true",
            ["ProjectTemplate:ApiVersioning:EnableHeaderVersioning"] = "true",
            ["ProjectTemplate:ApiVersioning:HeaderName"] = "X-Test-Api-Version"
        });

        ApplicationApiVersioningOptions options = factory.Services
            .GetRequiredService<IOptions<ApplicationApiVersioningOptions>>()
            .Value;

        Assert.Equal(2, options.DefaultMajorVersion);
        Assert.Equal(1, options.DefaultMinorVersion);
        Assert.False(options.AssumeDefaultVersionWhenUnspecified);
        Assert.False(options.ReportApiVersions);
        Assert.True(options.EnableUrlSegmentVersioning);
        Assert.True(options.EnableHeaderVersioning);
        Assert.Equal("X-Test-Api-Version", options.HeaderName);
    }

    private static ApplicationWebApplicationFactory CreateFactory(
        IReadOnlyDictionary<string, string?>? configurationValues = null)
    {
        return ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(configurationValues);
    }

    private sealed record ApplicationInformationResponse(
        string ApplicationName,
        string ApiVersion,
        string Message);
}
