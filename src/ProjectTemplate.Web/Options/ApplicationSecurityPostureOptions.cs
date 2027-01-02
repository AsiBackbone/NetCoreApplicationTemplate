namespace ProjectTemplate.Web.Options;

/// <summary>
/// Controls fail-fast validation for deployment security posture that cannot be expressed through framework options.
/// </summary>
public sealed class ApplicationSecurityPostureOptions
{
    /// <summary>
    /// Configuration section name for startup security posture settings.
    /// </summary>
    public const string SectionName = "ProjectTemplate:SecurityPosture";

    /// <summary>
    /// Gets or sets a value indicating whether non-Development startup must fail when <c>AllowedHosts</c> is missing
    /// or permits every host.
    /// </summary>
    public bool RequireExplicitAllowedHosts { get; set; } = true;
}
