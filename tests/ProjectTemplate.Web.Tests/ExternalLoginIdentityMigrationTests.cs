using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.EntityFrameworkCore.Migrations;
using Microsoft.Extensions.Logging.Abstractions;
using ProjectTemplate.Infrastructure.Data;
using ProjectTemplate.Infrastructure.Data.Entities;
using ProjectTemplate.Infrastructure.Data.ExternalLogins;
using ProjectTemplate.Infrastructure.Data.Options;

namespace ProjectTemplate.Web.Tests;

public sealed class ExternalLoginIdentityMigrationTests
{
    [Fact]
    public async Task OrdinalIdentityMigration_ExistingPersistedPair_RemainsResolvable()
    {
        await using SqliteConnection connection = new("Data Source=:memory:");
        await connection.OpenAsync(TestContext.Current.CancellationToken);

        await using ApplicationDbContext context = CreateContext(connection);
        IMigrator migrator = context.Database.GetService<IMigrator>();
        await migrator.MigrateAsync(
            "20260719170000_AddApplicationAuditReconciliation",
            TestContext.Current.CancellationToken);

        var accountId = Guid.NewGuid();
        var localUserId = Guid.NewGuid();
        var createdOnUtc = new DateTime(2026, 12, 2, 12, 0, 0, DateTimeKind.Utc);

        _ = await context.Database.ExecuteSqlAsync(
            $"""
            INSERT INTO "ExternalLoginAccounts"
                ("Id", "LocalUserId", "ProviderName", "NormalizedProviderName",
                 "ProviderUserId", "CreatedOnUtc", "ConcurrencyStamp")
            VALUES
                ({accountId}, {localUserId}, {"GitHub"}, {"GITHUB"},
                 {"CaseSensitiveUser"}, {createdOnUtc}, {"migration-stamp"})
            """,
            TestContext.Current.CancellationToken);

        await migrator.MigrateAsync(
            cancellationToken: TestContext.Current.CancellationToken);

        context.ChangeTracker.Clear();
        EfCoreExternalLoginAccountResolver resolver = new(context);

        ExternalLoginAccount? exact = await resolver.FindByProviderUserIdAsync(
            "GitHub",
            "CaseSensitiveUser",
            TestContext.Current.CancellationToken);
        ExternalLoginAccount? caseVariant = await resolver.FindByProviderUserIdAsync(
            "github",
            "casesensitiveuser",
            TestContext.Current.CancellationToken);

        Assert.NotNull(exact);
        Assert.Equal(accountId, exact.Id);
        Assert.Null(caseVariant);

        ExternalLoginAccount trackedAccount = await context.ExternalLoginAccounts.SingleAsync(
            account => account.Id == accountId,
            TestContext.Current.CancellationToken);
        byte[] persistedIdentityKey = context.Entry(trackedAccount)
            .Property<byte[]>(ExternalLoginIdentityKey.PropertyName)
            .CurrentValue!;

        Assert.Equal(
            ExternalLoginIdentityKey.Create(
                context.Database.ProviderName,
                exact.ProviderName,
                exact.ProviderUserId),
            persistedIdentityKey);
    }

    private static ApplicationDbContext CreateContext(SqliteConnection connection)
    {
        DbContextOptions<ApplicationDbContext> options = new DbContextOptionsBuilder<ApplicationDbContext>()
            .UseSqlite(connection)
            .Options;

        DataAccessOptions dataAccessOptions = new()
        {
            Auditing = new DataAuditingOptions
            {
                Enabled = false
            }
        };

        IApplicationSaveChangesPipeline saveChangesPipeline = new ApplicationSaveChangesPipeline(
            new TestCurrentActorAccessor(),
            Microsoft.Extensions.Options.Options.Create(dataAccessOptions));

        return new ApplicationDbContext(
            options,
            NullLogger<ApplicationDbContext>.Instance,
            new ApplicationSaveChangesInterceptor(saveChangesPipeline));
    }

    private sealed class TestCurrentActorAccessor : ICurrentActorAccessor
    {
        public string CurrentActor => "UnitTest";
    }
}
