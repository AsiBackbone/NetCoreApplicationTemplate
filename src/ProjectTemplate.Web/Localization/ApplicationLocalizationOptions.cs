namespace ProjectTemplate.Web.Localization;

/// <summary>
/// Configures the generated application's request-culture selection.
/// </summary>
public sealed class ApplicationLocalizationOptions
{
    /// <summary>
    /// The configuration section containing localization settings.
    /// </summary>
    public const string SectionName = "ProjectTemplate:Localization";

    /// <summary>
    /// Gets or sets the culture used when no request culture provider selects a supported culture.
    /// </summary>
    public string DefaultCulture { get; set; } = "en-US";

    /// <summary>
    /// Gets or sets the cultures the generated application accepts for formatting and UI resources.
    /// </summary>
    public string[] SupportedCultures { get; set; } = ["en-US"];
}
