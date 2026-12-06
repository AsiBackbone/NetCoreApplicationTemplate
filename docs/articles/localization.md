# Localization

> **Scope:** This article documents the generated application's internationalization baseline. It does not claim that NCAT supplies translations for every consuming application's target audience.

The generated application registers ASP.NET Core localization, selects request culture from the standard query-string, cookie, and `Accept-Language` providers, applies culture metadata to responses, and stores template-owned browser text in resource files. The default generated culture is `en-US`.

## Configuration

The culture contract is configured under `ProjectTemplate:Localization`:

```json
{
  "ProjectTemplate": {
    "Localization": {
      "DefaultCulture": "en-US",
      "SupportedCultures": [
        "en-US"
      ]
    }
  }
}
```

Both the default culture and every supported culture must be valid .NET culture names. The default culture must also appear in `SupportedCultures`; invalid configuration fails startup.

Environment-variable overrides use the normal configuration mapping:

```text
ProjectTemplate__Localization__DefaultCulture=fr-FR
ProjectTemplate__Localization__SupportedCultures__0=fr-FR
ProjectTemplate__Localization__SupportedCultures__1=en-US
```

## Adding a localization

1. Add the culture name to `SupportedCultures`.
2. Add a culture-specific resource alongside `Resources/Localization/SharedResource.resx`, such as `SharedResource.fr-FR.resx`.
3. Keep resource keys aligned with the neutral resource and translate the values.
4. Test query-string, cookie, and `Accept-Language` selection as appropriate for the application.
5. Validate text expansion, date and number formatting, right-to-left layout where applicable, accessibility, and fallback behavior.

The neutral English resource remains the fallback when a culture-specific value is absent. Consuming applications may replace the generated culture-selection policy, but should do so deliberately and preserve startup validation.

## Request behavior

Localization middleware runs after routing and before rate limiting, authentication, authorization, and endpoint execution. This makes `CurrentCulture` and `CurrentUICulture` available to controller and Razor Page rendering while preserving the template's order-sensitive security pipeline.

The generated HTML `lang` and `dir` attributes follow the selected UI culture, and `Content-Language` reports the applied response culture.
