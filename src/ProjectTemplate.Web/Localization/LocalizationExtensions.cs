using System.Globalization;
using Microsoft.AspNetCore.Localization;
using Microsoft.Extensions.Options;

namespace ProjectTemplate.Web.Localization;

/// <summary>
/// Registers and applies the generated application's localization baseline.
/// </summary>
public static class LocalizationExtensions
{
    /// <summary>
    /// Adds resource localization and validated request-culture options.
    /// </summary>
    /// <param name="services">The service collection.</param>
    /// <param name="configuration">The application configuration.</param>
    /// <returns>The same service collection for chaining.</returns>
    public static IServiceCollection AddApplicationLocalization(
        this IServiceCollection services,
        IConfiguration configuration)
    {
        services.AddLocalization(options => options.ResourcesPath = "Resources");

        services.AddOptions<ApplicationLocalizationOptions>()
            .Bind(configuration.GetSection(ApplicationLocalizationOptions.SectionName))
            .Validate(HasValidCultureNames, "Localization culture names must be valid .NET culture names.")
            .Validate(
                options => options.SupportedCultures.Contains(
                    options.DefaultCulture,
                    StringComparer.OrdinalIgnoreCase),
                "Localization DefaultCulture must be included in SupportedCultures.")
            .ValidateOnStart();

        services.AddOptions<RequestLocalizationOptions>()
            .Configure<IOptions<ApplicationLocalizationOptions>>((requestOptions, applicationOptions) =>
            {
                ApplicationLocalizationOptions configured = applicationOptions.Value;
                CultureInfo[] supportedCultures = [.. configured.SupportedCultures.Select(CultureInfo.GetCultureInfo)];

                requestOptions.DefaultRequestCulture = new RequestCulture(configured.DefaultCulture);
                requestOptions.SupportedCultures = supportedCultures;
                requestOptions.SupportedUICultures = supportedCultures;
                requestOptions.ApplyCurrentCultureToResponseHeaders = true;
            });

        return services;
    }

    /// <summary>
    /// Applies request localization using the configured providers and supported cultures.
    /// </summary>
    /// <param name="app">The application pipeline builder.</param>
    /// <returns>The same application builder for chaining.</returns>
    public static IApplicationBuilder UseApplicationLocalization(this IApplicationBuilder app)
    {
        return app.UseRequestLocalization();
    }

    private static bool HasValidCultureNames(ApplicationLocalizationOptions options)
    {
        if (string.IsNullOrWhiteSpace(options.DefaultCulture) ||
            options.SupportedCultures is null ||
            options.SupportedCultures.Length == 0 ||
            options.SupportedCultures.Any(string.IsNullOrWhiteSpace))
        {
            return false;
        }

        try
        {
            _ = CultureInfo.GetCultureInfo(options.DefaultCulture);
            foreach (string cultureName in options.SupportedCultures)
            {
                _ = CultureInfo.GetCultureInfo(cultureName);
            }

            return true;
        }
        catch (CultureNotFoundException)
        {
            return false;
        }
    }
}
