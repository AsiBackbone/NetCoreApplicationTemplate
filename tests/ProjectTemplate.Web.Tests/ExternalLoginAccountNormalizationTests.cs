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

public sealed class ExternalLoginAccountNormalizationTests
{
    [Fact]
    public void IdentityKey_AmbiguousConcatenations_ProduceDistinctValues()
    {
        byte[] first = ExternalLoginIdentityKey.Create(
            "Microsoft.EntityFrameworkCore.Sqlite",
            "ab",
            "c");
        byte[] second = ExternalLoginIdentityKey.Create(
            "Microsoft.EntityFrameworkCore.Sqlite",
            "a",
            "bc");

        Assert.NotEqual(first, second);
    }

    [Fact]
    public void IdentityKey_MaximumSqlServerIdentity_FitsConfiguredIndexLength()
    {
        byte[] identityKey = ExternalLoginIdentityKey.Create(
            "Microsoft.EntityFrameworkCore.SqlServer",
            new string('p', 100),
            new string('u', 256));

        Assert.Equal(ExternalLoginIdentityKey.MaximumSqlServerKeyLength, identityKey.Length);
    }

    [Theory]
    [InlineData("", "provider-user")]
    [InlineData("GitHub", "   ")]
    public void IdentityKey_BlankIdentityComponent_ThrowsArgumentException(
        string providerName,
        string providerUserId)
    {
        Assert.Throws<ArgumentException>(() => ExternalLoginIdentityKey.Create(
            "Microsoft.EntityFrameworkCore.Sqlite",
            providerName,
            providerUserId));
    }

    [Fact]
    public async Task SaveChangesAsync_IdentityValuesRemainExactAndLookupColumnsAreNormalized()
    {
        await using SqliteConnection connection = await CreateOpenConnectionAsync();

        await using ApplicationDbContext context = CreateContext(connection, auditingEnabled: false);
        await context.Database.EnsureCreatedAsync(TestContext.Current.CancellationToken);

        ExternalLoginAccount account = new()
        {
            LocalUserId = Guid.NewGuid(),
            ProviderName = " GitHub ",
            ProviderUserId = " provider-user-123 ",
            DisplayName = " Test User ",
            Email = " User@Example.Com ",
            CreatedOnUtc = DateTime.UtcNow
        };

        await context.ExternalLoginAccounts.AddAsync(account, TestContext.Current.CancellationToken);
        await context.SaveChangesAsync(TestContext.Current.CancellationToken);

        context.ChangeTracker.Clear();

        ExternalLoginAccount persisted = await context.ExternalLoginAccounts
            .SingleAsync(item => item.Id == account.Id, TestContext.Current.CancellationToken);

        Assert.Equal(" GitHub ", persisted.ProviderName);
        Assert.Equal("GITHUB", persisted.NormalizedProviderName);
        Assert.Equal(" provider-user-123 ", persisted.ProviderUserId);
        Assert.Equal("Test User", persisted.DisplayName);
        Assert.Equal("User@Example.Com", persisted.Email);
        Assert.Equal("USER@EXAMPLE.COM", persisted.NormalizedEmail);
    }

    [Fact]
    public async Task FindByProviderUserIdAsync_ProviderNameCasingAndWhitespace_ReturnsNull()
    {
        await using SqliteConnection connection = await CreateOpenConnectionAsync();

        await using ApplicationDbContext context = CreateContext(connection, auditingEnabled: false);
        await context.Database.EnsureCreatedAsync(TestContext.Current.CancellationToken);

        ExternalLoginAccount account = new()
        {
            LocalUserId = Guid.NewGuid(),
            ProviderName = "GitHub",
            ProviderUserId = "case-sensitive-user",
            DisplayName = "Case Test",
            Email = "case@example.com",
            CreatedOnUtc = DateTime.UtcNow
        };

        await context.ExternalLoginAccounts.AddAsync(account, TestContext.Current.CancellationToken);
        await context.SaveChangesAsync(TestContext.Current.CancellationToken);

        EfCoreExternalLoginAccountResolver resolver = new(context);

        ExternalLoginAccount? result = await resolver.FindByProviderUserIdAsync(
            " github ",
            "case-sensitive-user",
            TestContext.Current.CancellationToken);

        Assert.Null(result);
    }

    [Fact]
    public async Task FindByProviderUserIdAsync_DifferentProviderUserIdCasing_ReturnsNull()
    {
        await using SqliteConnection connection = await CreateOpenConnectionAsync();

        await using ApplicationDbContext context = CreateContext(connection, auditingEnabled: false);
        await context.Database.EnsureCreatedAsync(TestContext.Current.CancellationToken);

        ExternalLoginAccount account = new()
        {
            LocalUserId = Guid.NewGuid(),
            ProviderName = "GitHub",
            ProviderUserId = "CaseSensitiveUser",
            DisplayName = "Case Sensitive User",
            Email = "case-sensitive@example.com",
            CreatedOnUtc = DateTime.UtcNow
        };

        await context.ExternalLoginAccounts.AddAsync(account, TestContext.Current.CancellationToken);
        await context.SaveChangesAsync(TestContext.Current.CancellationToken);

        EfCoreExternalLoginAccountResolver resolver = new(context);

        ExternalLoginAccount? result = await resolver.FindByProviderUserIdAsync(
            "GitHub",
            "casesensitiveuser",
            TestContext.Current.CancellationToken);

        Assert.Null(result);
    }

    [Fact]
    public async Task SaveChangesAsync_DecomposedUnicode_NormalizesToFormC()
    {
        await using SqliteConnection connection = await CreateOpenConnectionAsync();

        await using ApplicationDbContext context = CreateContext(connection, auditingEnabled: false);
        await context.Database.EnsureCreatedAsync(TestContext.Current.CancellationToken);

        string decomposedDisplayName = "Jose\u0301 User";

        ExternalLoginAccount account = new()
        {
            LocalUserId = Guid.NewGuid(),
            ProviderName = "GitHub",
            ProviderUserId = "unicode-user",
            DisplayName = decomposedDisplayName,
            Email = "unicode@example.com",
            CreatedOnUtc = DateTime.UtcNow
        };

        await context.ExternalLoginAccounts.AddAsync(account, TestContext.Current.CancellationToken);
        await context.SaveChangesAsync(TestContext.Current.CancellationToken);

        context.ChangeTracker.Clear();

        ExternalLoginAccount persisted = await context.ExternalLoginAccounts
            .SingleAsync(item => item.Id == account.Id, TestContext.Current.CancellationToken);

        Assert.Equal("José User", persisted.DisplayName);
        Assert.True(persisted.DisplayName!.IsNormalized(System.Text.NormalizationForm.FormC));
    }

    [Fact]
    public async Task FindByProviderUserIdAsync_UnicodeEquivalentIdentity_ReturnsNull()
    {
        await using SqliteConnection connection = await CreateOpenConnectionAsync();

        await using ApplicationDbContext context = CreateContext(connection, auditingEnabled: false);
        await context.Database.EnsureCreatedAsync(TestContext.Current.CancellationToken);

        ExternalLoginAccount account = new()
        {
            LocalUserId = Guid.NewGuid(),
            ProviderName = "GitHub",
            ProviderUserId = "Jose\u0301",
            CreatedOnUtc = DateTime.UtcNow
        };

        await context.ExternalLoginAccounts.AddAsync(account, TestContext.Current.CancellationToken);
        await context.SaveChangesAsync(TestContext.Current.CancellationToken);

        EfCoreExternalLoginAccountResolver resolver = new(context);

        ExternalLoginAccount? result = await resolver.FindByProviderUserIdAsync(
            "GitHub",
            "Jos\u00e9",
            TestContext.Current.CancellationToken);

        Assert.Null(result);
    }

    [Fact]
    public async Task OrdinalIdentityMigration_ExistingPersistedPair_RemainsResolvable()
    {
        await using SqliteConnection connection = await CreateOpenConnectionAsync();

        await using ApplicationDbContext context = CreateContext(connection, auditingEnabled: false);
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

    private static async Task<SqliteConnection> CreateOpenConnectionAsync()
    {
        SqliteConnection connection = new("Data Source=:memory:");

        await connection.OpenAsync(TestContext.Current.CancellationToken);

        return connection;
    }

    private static ApplicationDbContext CreateContext(
        SqliteConnection connection,
        bool auditingEnabled = true)
    {
        DbContextOptions<ApplicationDbContext> options = new DbContextOptionsBuilder<ApplicationDbContext>()
            .UseSqlite(connection)
            .Options;

        DataAccessOptions dataAccessOptions = new()
        {
            Auditing = new DataAuditingOptions
            {
                Enabled = auditingEnabled
            }
        };

        IApplicationSaveChangesPipeline saveChangesPipeline = new ApplicationSaveChangesPipeline(
            new TestCurrentActorAccessor(),
            Microsoft.Extensions.Options.Options.Create(dataAccessOptions));

        var interceptorForSavePipeline = new ApplicationSaveChangesInterceptor(saveChangesPipeline);

        return new ApplicationDbContext(
            options,
            NullLogger<ApplicationDbContext>.Instance,
            interceptorForSavePipeline);
    }

    private sealed class TestCurrentActorAccessor : ICurrentActorAccessor
    {
        public string CurrentActor => "UnitTest";
    }
}
