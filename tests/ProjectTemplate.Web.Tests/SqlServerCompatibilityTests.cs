using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using ProjectTemplate.Infrastructure.Data;
using ProjectTemplate.Infrastructure.Data.Extensions;

namespace ProjectTemplate.Web.Tests;

public sealed class SqlServerCompatibilityTests
{
    [Fact]
    public void SqlServer2019_TranslatesMathMaxWithoutGreatest()
    {
        using ServiceProvider services = CreateServices("SqlServer");
        using IServiceScope scope = services.CreateScope();
        using ApplicationDbContext context = scope.ServiceProvider
            .GetRequiredService<ApplicationDbContext>();

        // Translation is checked without opening a SQL Server connection. Actual
        // compatibility level and execution must also be tested on SQL Server 2019.
        string sql = context.AuditRecords
            .Select(record => Math.Max(record.Entity.Length, record.State.Length))
            .ToQueryString();

        Assert.DoesNotContain("GREATEST(", sql, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("LEAST(", sql, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void SqlServer2019_DbContextFactoryUsesSameTranslationBaseline()
    {
        using ServiceProvider services = CreateServices("SqlServer");
        using IServiceScope scope = services.CreateScope();
        IDbContextFactory<ApplicationDbContext> factory = scope.ServiceProvider
            .GetRequiredService<IDbContextFactory<ApplicationDbContext>>();
        using ApplicationDbContext context = factory.CreateDbContext();

        string sql = context.AuditRecords
            .Select(record => Math.Max(record.Entity.Length, record.State.Length))
            .ToQueryString();

        Assert.DoesNotContain("GREATEST(", sql, StringComparison.OrdinalIgnoreCase);
    }

    [Fact]
    public void DisabledDataAccess_DoesNotRequireConnectionStringOrRegisterDbContext()
    {
        using ServiceProvider services = CreateServices("None");

        Assert.Null(services.GetService<ApplicationDbContext>());
        Assert.Null(services.GetService<IDbContextFactory<ApplicationDbContext>>());
    }

    private static ServiceProvider CreateServices(string provider)
    {
        IConfiguration configuration = new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ProjectTemplate:DataAccess:Provider"] = provider,
                ["ProjectTemplate:DataAccess:ConnectionStringName"] = "ApplicationSqlServer",
                ["ConnectionStrings:ApplicationSqlServer"] =
                    "Server=localhost;Database=Application;Integrated Security=True;Encrypt=True;TrustServerCertificate=False"
            })
            .Build();

        ServiceCollection services = new();
        services.AddLogging();
        services.AddApplicationInfrastructureDataAccess(configuration);
        return services.BuildServiceProvider();
    }
}
