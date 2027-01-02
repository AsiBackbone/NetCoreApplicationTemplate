using System.Text;
using Microsoft.Extensions.Configuration;
using ProjectTemplate.Web.Options;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Verifies the .NET 11 configuration-provider behavior relied upon by security-critical template settings.
/// </summary>
[Collection(nameof(EnvironmentVariableConfigurationGroup))]
public sealed class ConfigurationProviderPrecedenceTests
{
    public static TheoryData<string, string> SecurityCriticalSettings =>
        new()
        {
            { "AllowedHosts", "app.example.com" },
            { "ProjectTemplate:DataProtection:ApplicationName", "ProjectTemplate.Web" },
            { "ProjectTemplate:DataProtection:KeyRingPath", "/var/lib/projecttemplate/keys" },
            { "ProjectTemplate:ForwardedHeaders:KnownProxies:0", "10.0.0.10" },
            { "ProjectTemplate:RateLimiting:GlobalFixedWindow:PermitLimit", "60" },
            { "ProjectTemplate:Authentication:DefaultScheme", "Cookies" },
            { "ProjectTemplate:Authentication:Providers:OpenIdConnect:SaveTokens", "false" },
            { "ProjectTemplate:Authorization:RoleClaimType", "application:role" },
            { "ProjectTemplate:SecurityHeaders:ContentSecurityPolicy", "default-src 'self'" }
        };

    [Theory]
    [MemberData(nameof(SecurityCriticalSettings))]
    public void ChainedConfiguration_EmptyValueOverridesEarlierSecuritySetting(
        string key,
        string safeValue)
    {
        IConfiguration chained = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?> { [key] = string.Empty })
            .Build();
        IConfiguration configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?> { [key] = safeValue })
            .AddConfiguration(chained)
            .Build();

        Assert.Equal(string.Empty, configuration[key]);
    }

    [Fact]
    public void JsonConfiguration_EmptyValueOverridesEarlierSecuritySetting()
    {
        const string json = /*lang=json,strict*/ """
            {
              "ProjectTemplate": {
                "RateLimiting": {
                  "GlobalFixedWindow": {
                    "PermitLimit": ""
                  }
                }
              }
            }
            """;
        using MemoryStream stream = new(Encoding.UTF8.GetBytes(json));
        IConfiguration configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ProjectTemplate:RateLimiting:GlobalFixedWindow:PermitLimit"] = "60"
            })
            .AddJsonStream(stream)
            .Build();

        Assert.Equal(string.Empty, configuration["ProjectTemplate:RateLimiting:GlobalFixedWindow:PermitLimit"]);
        _ = Assert.Throws<InvalidOperationException>(() =>
            configuration.GetSection("ProjectTemplate:RateLimiting").Get<ApplicationRateLimitingOptions>());
    }

    [Fact]
    public void EnvironmentConfiguration_EmptyValueOverridesEarlierSecuritySetting()
    {
        string prefix = $"NCAT741_{Guid.NewGuid():N}_";
        string environmentKey = $"{prefix}ProjectTemplate__Authentication__DefaultScheme";

        try
        {
            Environment.SetEnvironmentVariable(environmentKey, string.Empty);

            IConfiguration configuration = new ConfigurationBuilder()
                .AddInMemoryCollection(new Dictionary<string, string?>
                {
                    ["ProjectTemplate:Authentication:DefaultScheme"] = "Cookies"
                })
                .AddEnvironmentVariables(prefix)
                .Build();

            Assert.Equal(string.Empty, configuration["ProjectTemplate:Authentication:DefaultScheme"]);
        }
        finally
        {
            Environment.SetEnvironmentVariable(environmentKey, null);
        }
    }
}

[CollectionDefinition(nameof(EnvironmentVariableConfigurationGroup), DisableParallelization = true)]
public sealed class EnvironmentVariableConfigurationGroup;
