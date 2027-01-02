using System.Net;
using System.Text.RegularExpressions;
using ProjectTemplate.Web.Tests.Extensions;
using ProjectTemplate.Web.Tests.Infrastructure;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Protects the generated browser document's baseline accessibility contracts.
/// </summary>
public sealed partial class AccessibilityTests
{
    /// <summary>
    /// Verifies that every template-owned browser page exposes language, direction, skip navigation, and a main target
    /// without introducing a positive tab order.
    /// </summary>
    /// <param name="path">The browser route to request.</param>
    /// <param name="expectedStatusCode">The expected response status.</param>
    [Theory]
    [InlineData("/", HttpStatusCode.OK)]
    [InlineData("/Account/Login", HttpStatusCode.OK)]
    [InlineData("/Account/AccessDenied", HttpStatusCode.Forbidden)]
    [InlineData("/missing-browser-page", HttpStatusCode.NotFound)]
    public async Task BrowserPages_ExposeAccessibleDocumentNavigation(
        string path,
        HttpStatusCode expectedStatusCode)
    {
        using var factory = ApplicationWebApplicationFactory.CreateAllowingAnonymousAccess();
        using HttpClient client = factory.CreateHttpsClient();

        using HttpResponseMessage response = await client.GetAsync(path, TestContext.Current.CancellationToken);
        string content = await response.Content.ReadAsStringAsync(TestContext.Current.CancellationToken);

        Assert.Equal(expectedStatusCode, response.StatusCode);
        Assert.Equal("text/html", response.Content.Headers.ContentType?.MediaType);
        Assert.Contains("<html lang=\"en-US\" dir=\"ltr\">", content, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("class=\"skip-link\" href=\"#main-content\"", content, StringComparison.OrdinalIgnoreCase);
        Assert.Contains("id=\"main-content\" tabindex=\"-1\"", content, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotMatch(PositiveTabIndex(), content);
    }

    /// <summary>
    /// Verifies keyboard-focus and Windows high-contrast contracts in the generated stylesheet.
    /// </summary>
    [Fact]
    public void LandingStyles_IncludeKeyboardAndForcedColorContracts()
    {
        string solutionRoot = GetSolutionRoot();
        string stylesheet = File.ReadAllText(
            Path.Combine(solutionRoot, "src", "ProjectTemplate.Web", "wwwroot", "css", "landing.css"));

        Assert.Contains(".skip-link:focus", stylesheet, StringComparison.Ordinal);
        Assert.Contains(":focus-visible", stylesheet, StringComparison.Ordinal);
        Assert.Contains("@media (forced-colors: active)", stylesheet, StringComparison.Ordinal);
    }

    [GeneratedRegex("tabindex\\s*=\\s*[\"'](?:[1-9]|[1-9][0-9]+)[\"']", RegexOptions.IgnoreCase)]
    private static partial Regex PositiveTabIndex();

    private static string GetSolutionRoot()
    {
        DirectoryInfo? directory = new(AppContext.BaseDirectory);

        while (directory is not null)
        {
            if (Directory.EnumerateFiles(directory.FullName, "*.slnx").Any())
            {
                return directory.FullName;
            }

            directory = directory.Parent;
        }

        throw new DirectoryNotFoundException(
            $"Could not locate solution root from '{AppContext.BaseDirectory}'.");
    }
}
