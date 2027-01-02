namespace ProjectTemplate.Web.Options;

/// <summary>
/// Controls exposure of the machine-readable API contract at application startup.
/// </summary>
public sealed class ApplicationOpenApiOptions
{
    public const string SectionName = "ProjectTemplate:OpenApi";

    public bool Enabled { get; set; }
}
