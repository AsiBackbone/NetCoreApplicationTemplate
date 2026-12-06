using System.Net;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Options;
using ProjectTemplate.Web.Localization;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Verifies the generated application's culture-selection and localization configuration contracts.
/// </summary>
public sealed class LocalizationTests
{
    /// <summary>
    /// Verifies the default culture is applied to response metadata and the HTML document.
    /// </summary>
    [Fact]
    public async Task DefaultCulture_IsAppliedToResponseAndDocument()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync("/", TestContext.Current.CancellationToken);
        string content = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Contains("en-US", response.Content.Headers.ContentLanguage);
        Assert.Contains("<html lang=\"en-US\" dir=\"ltr\">", content, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// Verifies a configured supported culture can be selected through the standard Accept-Language provider.
    /// Neutral resources deliberately fall back to English until a consumer adds a culture-specific resource.
    /// </summary>
    [Fact]
    public async Task SupportedAcceptLanguage_SelectsRequestCultureAndPreservesResourceFallback()
    {
        Dictionary<string, string?> configuration = new()
        {
            ["ProjectTemplate:Localization:DefaultCulture"] = "en-US",
            ["ProjectTemplate:Localization:SupportedCultures:0"] = "en-US",
            ["ProjectTemplate:Localization:SupportedCultures:1"] = "ar-SA"
        };

        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(configuration);
        using HttpClient client = factory.CreateHttpsClient();
        client.DefaultRequestHeaders.AcceptLanguage.ParseAdd("ar-SA");

        using HttpResponseMessage response = await client.GetAsync("/", TestContext.Current.CancellationToken);
        string content = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Contains("ar-SA", response.Content.Headers.ContentLanguage);
        Assert.Contains("<html lang=\"ar-SA\" dir=\"rtl\">", content, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("Secure defaults", content, StringComparison.Ordinal);
    }

    /// <summary>
    /// Verifies localized titles retain their value when the shared MVC layout renders them.
    /// </summary>
    [Fact]
    public async Task LocalizedMvcTitle_IsRenderedBySharedLayout()
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(
            "/Account/Login",
            TestContext.Current.CancellationToken);
        string content = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
        Assert.Contains("<title>Sign In - ProjectTemplate</title>", content, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>
    /// Verifies invalid culture names fail startup validation rather than silently changing request behavior.
    /// </summary>
    [Fact]
    public void InvalidCultureName_FailsOptionsValidation()
    {
        Dictionary<string, string?> configuration = new()
        {
            ["ProjectTemplate:Localization:DefaultCulture"] = "invalid culture!",
            ["ProjectTemplate:Localization:SupportedCultures:0"] = "invalid culture!"
        };

        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess(configuration);

        OptionsValidationException exception = Assert.Throws<OptionsValidationException>(
            () => factory.Services.GetRequiredService<IOptions<ApplicationLocalizationOptions>>().Value);

        Assert.Contains(
            "valid .NET culture names",
            exception.Message,
            StringComparison.OrdinalIgnoreCase);
    }
}
