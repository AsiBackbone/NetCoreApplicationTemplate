using System.Globalization;
using System.Net;
using Microsoft.Data.SqlClient;
using Microsoft.Data.Sqlite;
using Microsoft.EntityFrameworkCore;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Diagnostics.HealthChecks;
using Microsoft.Extensions.Options;
using ProjectTemplate.Infrastructure.Data;
using ProjectTemplate.Infrastructure.Data.Auditing;
using ProjectTemplate.Infrastructure.Data.Entities;
using ProjectTemplate.Infrastructure.Data.Extensions;
using ProjectTemplate.Infrastructure.Data.ExternalLogins;
using ProjectTemplate.Web.Tests.Infrastructure;
using ProjectTemplate.Web.Tests.Extensions;

namespace ProjectTemplate.Web.Tests;

// Maintainer-only probe, copied into a disposable installed-package scaffold by the release validator.
public sealed class ProviderReleaseTests
{
    [Fact]
    public async Task GeneratedProvider_ReleaseContract()
    {
        CancellationToken cancellationToken = TestContext.Current.CancellationToken;
        string stage = Environment.GetEnvironmentVariable("NCAT742_STAGE")
            ?? throw new InvalidOperationException("The provider validation stage is required.");
        string settingsPath = Environment.GetEnvironmentVariable("NCAT742_SETTINGS")
            ?? throw new InvalidOperationException("The generated appsettings path is required.");
        IConfigurationRoot configuration = new ConfigurationBuilder().AddJsonFile(settingsPath).Build();
        try
        {
            string? provider = configuration["ProjectTemplate:DataAccess:Provider"];
            switch (stage)
            {
                case "None":
                    Assert.Equal("None", provider);
                    await ValidateDisabledAsync(cancellationToken);
                    break;
                case "Sqlite":
                    Assert.Equal("Sqlite", provider);
                    await ValidateSqliteAsync(cancellationToken);
                    break;
                case "SqlServerScaffold":
                case "SqlServerEmpty":
                case "SqlServerInitial":
                    Assert.Equal("SqlServer", provider);
                    AssertSecureConnection(configuration.GetConnectionString("ApplicationSqlServer")!);
                    await ValidateSqlServerAsync(stage, cancellationToken);
                    break;
                default:
                    throw new InvalidOperationException("Unknown provider validation stage.");
            }
        }
        finally
        {
            (configuration as IDisposable)?.Dispose();
        }
    }

    private static async Task ValidateDisabledAsync(CancellationToken cancellationToken)
    {
        using ServiceProvider services = CreateServices("None", null);
        using IServiceScope scope = services.CreateScope();
        AssertDisabled(scope.ServiceProvider);

        using ApplicationWebApplicationFactory factory = new(new Dictionary<string, string?>());
        using IServiceScope hostScope = factory.Services.CreateScope();
        AssertDisabled(hostScope.ServiceProvider);
        HealthCheckServiceOptions health = hostScope.ServiceProvider
            .GetRequiredService<IOptions<HealthCheckServiceOptions>>().Value;
        Assert.DoesNotContain(health.Registrations, check => check.Name == "application-database");
        using HttpClient client = factory.CreateHttpsClient();
        using HttpResponseMessage response = await client.GetAsync("/health/live", cancellationToken);
        Assert.Equal(HttpStatusCode.OK, response.StatusCode);
    }

    private static void AssertDisabled(IServiceProvider services)
    {
        Assert.Null(services.GetService<ApplicationDbContext>());
        Assert.Null(services.GetService<IDbContextFactory<ApplicationDbContext>>());
        Assert.Null(services.GetService<IApplicationAuditStore>());
        Assert.Null(services.GetService<IExternalLoginAccountResolver>());
    }

    private static async Task ValidateSqliteAsync(CancellationToken cancellationToken)
    {
        // An open in-memory connection lets the empty migration assembly be tested without touching a file.
        await using SqliteConnection emptyConnection = new("Data Source=:memory:");
        await emptyConnection.OpenAsync(cancellationToken);
        await using DbContext empty = new(new DbContextOptionsBuilder().UseSqlite(emptyConnection).Options);
        Assert.Empty(empty.Database.GetMigrations());
        await AssertMissingMigrationsAsync(empty, cancellationToken);

        // The real scaffold uses its shipped migration assembly, not EnsureCreated.
        string path = Path.Combine(Path.GetTempPath(), $"ncat742-{Guid.NewGuid():N}.db");
        try
        {
            SqliteConnectionStringBuilder connection = new() { DataSource = path, Pooling = false };
            using ServiceProvider services = CreateServices("Sqlite", connection.ConnectionString);
            using IServiceScope scope = services.CreateScope();
            ApplicationDbContext context = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();
            Assert.NotEmpty(context.Database.GetMigrations());
            Assert.False(File.Exists(path));
            await context.Database.MigrateAsync(cancellationToken);
            Assert.Equal(context.Database.GetMigrations(), await context.Database.GetAppliedMigrationsAsync(cancellationToken));
            await context.Database.MigrateAsync(cancellationToken); // already-current schema is safe
            await VerifyMaterializationAsync(scope.ServiceProvider, context, cancellationToken);
            await VerifyAuditRecoveryAsync(scope.ServiceProvider, context, cancellationToken);
        }
        finally
        {
            File.Delete(path);
        }
    }

    private static async Task ValidateSqlServerAsync(string stage, CancellationToken cancellationToken)
    {
        if (stage == "SqlServerScaffold")
        {
            using ApplicationWebApplicationFactory factory = new(new Dictionary<string, string?>());
            using IServiceScope scope = factory.Services.CreateScope();
            ApplicationDbContext context = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();
            Assert.True(context.Database.IsSqlServer());
            Assert.Empty(context.Database.GetMigrations());
            return;
        }

        string connectionString = Environment.GetEnvironmentVariable("NCAT742_SQLSERVER_CONNECTION_STRING")
            ?? throw new InvalidOperationException("An explicit disposable SQL Server database is required.");
        SqlConnectionStringBuilder connection = AssertSecureConnection(connectionString);
        Assert.True(connection.InitialCatalog.StartsWith("NCAT742_", StringComparison.OrdinalIgnoreCase),
            "Use a dedicated pre-created NCAT742_ database; never use an application database.");
        Assert.True(string.IsNullOrEmpty(connection.AttachDBFilename), "File attachment is not supported.");

        using ServiceProvider services = CreateServices("SqlServer", connectionString);
        using IServiceScope scopeForDatabase = services.CreateScope();
        ApplicationDbContext db = scopeForDatabase.ServiceProvider.GetRequiredService<ApplicationDbContext>();
        Assert.True(db.Database.IsSqlServer());

        // Open an existing database before Migrate can run; never create, drop, or change its compatibility level.
        await db.Database.OpenConnectionAsync(cancellationToken);
        await using (var command = db.Database.GetDbConnection().CreateCommand())
        {
            command.CommandText = """
                SELECT CONVERT(int, SERVERPROPERTY('ProductMajorVersion')),
                       CONVERT(int, compatibility_level), DB_NAME(),
                       HAS_PERMS_BY_NAME(DB_NAME(), 'DATABASE', 'VIEW DEFINITION'),
                       (SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped = 0 AND type = 'U')
                FROM sys.databases WHERE database_id = DB_ID()
                """;
            await using var reader = await command.ExecuteReaderAsync(cancellationToken);
            Assert.True(await reader.ReadAsync(cancellationToken));
            int engineMajor = reader.GetInt32(0);
            int compatibility = reader.GetInt32(1);
            Assert.True(engineMajor >= 15, "SQL Server 2019 or newer is required.");
            Assert.Equal(150, compatibility);
            Assert.Equal(connection.InitialCatalog, reader.GetString(2), ignoreCase: true);
            Assert.Equal(1, reader.GetInt32(3));
            Assert.Equal(0, reader.GetInt32(4));
            TestContext.Current.SendDiagnosticMessage("SQL Server major version {0}, database compatibility {1}.", engineMajor, compatibility);
        }

        if (stage == "SqlServerEmpty")
        {
            Assert.Empty(db.Database.GetMigrations());
            await AssertMissingMigrationsAsync(db, cancellationToken);
            await using var command = db.Database.GetDbConnection().CreateCommand();
            command.CommandText = "SELECT COUNT(*) FROM sys.objects WHERE is_ms_shipped = 0 AND type = 'U'";
            Assert.Equal(0, Convert.ToInt32(await command.ExecuteScalarAsync(cancellationToken), CultureInfo.InvariantCulture));
            return;
        }

        string migration = Assert.Single(db.Database.GetMigrations());
        Assert.EndsWith("_InitialSqlServer", migration, StringComparison.Ordinal);
        await db.Database.MigrateAsync(cancellationToken);
        Assert.Equal(migration, Assert.Single(await db.Database.GetAppliedMigrationsAsync(cancellationToken)));
        await db.Database.MigrateAsync(cancellationToken);
        await VerifyMaterializationAsync(scopeForDatabase.ServiceProvider, db, cancellationToken);
        await VerifyAuditRecoveryAsync(scopeForDatabase.ServiceProvider, db, cancellationToken);

        // A server-side predicate and CASE projections cannot silently fall back to client evaluation.
        var query = db.AuditRecords.Where(record => record.Entity.Length > 0)
            .Select(record => new
            {
                Maximum = record.Entity.Length > record.State.Length ? record.Entity.Length : record.State.Length,
                Minimum = record.Entity.Length < record.State.Length ? record.Entity.Length : record.State.Length
            });
        string sql = query.ToQueryString();
        Assert.Contains("CASE", sql, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("GREATEST(", sql, StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("LEAST(", sql, StringComparison.OrdinalIgnoreCase);
        Assert.NotEmpty(await query.ToListAsync(cancellationToken));
        // Math.Max/Min are allowed in the final projection at 150 (including client evaluation).
        // A 160-only server-side translation is not a compatibility guarantee at 150.
        var mathQuery = db.AuditRecords.Select(record => new
        {
            Maximum = Math.Max(record.Entity.Length, record.State.Length),
            Minimum = Math.Min(record.Entity.Length, record.State.Length)
        });
        Assert.DoesNotContain("GREATEST(", mathQuery.ToQueryString(), StringComparison.OrdinalIgnoreCase);
        Assert.DoesNotContain("LEAST(", mathQuery.ToQueryString(), StringComparison.OrdinalIgnoreCase);
        Assert.NotEmpty(await mathQuery.ToListAsync(cancellationToken));
        decimal rounded = await db.Database.SqlQueryRaw<decimal>(
            "SELECT CAST(12.3456 AS decimal(9,3)) AS [Value]").SingleAsync(cancellationToken);
        Assert.Equal(12.346m, rounded);
    }

    private static async Task VerifyAuditRecoveryAsync(
        IServiceProvider services, ApplicationDbContext context, CancellationToken cancellationToken)
    {
        string batch = Guid.NewGuid().ToString("N");
        var record = new AuditRecord
        {
            MutationBatchId = batch,
            Entity = "RecoveryProbe",
            State = "Added",
            CurrentValues = "{}",
            ModifiedOnUtc = DateTime.UtcNow.AddMinutes(-10)
        };
        context.AuditRecords.Add(record);
        _ = await context.SaveChangesAsync(cancellationToken);
        using var metrics = new ApplicationAuditReconciliationMetrics();
        var reconciler = new ApplicationAuditReconciler(
            context,
            services.GetRequiredService<IApplicationMutationManifestVerifier>(),
            Microsoft.Extensions.Options.Options.Create(new ApplicationAuditReconciliationOptions
            {
                CompletionGracePeriod = TimeSpan.Zero
            }),
            metrics,
            TimeProvider.System);
        await using (var transaction = await context.Database.BeginTransactionAsync(cancellationToken))
        {
            _ = await reconciler.ReconcileAsync(cancellationToken);
            Assert.True(await context.ApplicationAuditReconciliationFindings.AnyAsync(
                item => item.MutationBatchId == batch, cancellationToken));
            await transaction.RollbackAsync(cancellationToken);
        }

        Assert.False(await context.ApplicationAuditReconciliationFindings.AnyAsync(
            item => item.MutationBatchId == batch, cancellationToken));
        _ = await reconciler.ReconcileAsync(cancellationToken);
        ApplicationAuditReconciliationFinding finding = await context.ApplicationAuditReconciliationFindings
            .AsNoTracking().SingleAsync(item => item.MutationBatchId == batch &&
                item.ReasonCode == ApplicationAuditReconciliationReasonCodes.MissingCompletion, cancellationToken);
        var request = new ApplicationAuditReconciliationRemediationRequest("ProbeReviewed", "provider-probe", ResolveFinding: true);
        await using (var transaction = await context.Database.BeginTransactionAsync(cancellationToken))
        {
            _ = await reconciler.RecordRemediationAsync(finding.Id, request, cancellationToken);
            await transaction.RollbackAsync(cancellationToken);
        }

        Assert.False(await context.ApplicationAuditReconciliationRemediations.AnyAsync(
            item => item.FindingId == finding.Id, cancellationToken));
        ApplicationAuditReconciliationRemediationItem remediation = await reconciler.RecordRemediationAsync(
            finding.Id, request, cancellationToken);
        Assert.Equal(remediation.Id, await context.ApplicationAuditReconciliationRemediations.AsNoTracking()
            .Where(item => item.FindingId == finding.Id).Select(item => item.Id).SingleAsync(cancellationToken));

        var publisher = new RecoveryPublisher();
        var outbox = new ApplicationAuditCompletionOutbox(context,
            Microsoft.Extensions.Options.Options.Create(new ApplicationAuditCompletionOutboxOptions
            {
                DefaultDestination = publisher.Destination
            }), [publisher], TimeProvider.System);
        ApplicationMutationManifest manifest = services.GetRequiredService<IApplicationMutationManifestBuilder>().Build([record]);
        IApplicationMutationManifestHasher hasher = services.GetRequiredService<IApplicationMutationManifestHasher>();
        var receipt = new ApplicationMutationAuditReceipt(batch, 1, "Committed", DateTimeOffset.UtcNow,
            hasher.ComputeHash(manifest), hasher.Algorithm, manifest.SchemaVersion);
        ApplicationAuditCompletionOutboxEntry staged = Assert.IsType<ApplicationAuditCompletionOutboxEntry>(
            await outbox.StageAsync(context, receipt, cancellationToken: cancellationToken));
        _ = await context.SaveChangesAsync(cancellationToken);
        string key = staged.IdempotencyKey;
        context.ChangeTracker.Clear();
        await using (var transaction = await context.Database.BeginTransactionAsync(cancellationToken))
        {
            _ = await outbox.DispatchReadyAsync(cancellationToken);
            Assert.Equal(key, Assert.Single(publisher.Keys));
            await transaction.RollbackAsync(cancellationToken);
        }

        context.ChangeTracker.Clear();
        Assert.Equal(ApplicationAuditCompletionOutboxStatuses.Pending,
            await context.ApplicationAuditCompletionOutboxEntries.AsNoTracking()
                .Where(item => item.Id == staged.Id).Select(item => item.Status).SingleAsync(cancellationToken));
        _ = await outbox.DispatchReadyAsync(cancellationToken);
        Assert.Equal([key, key], publisher.Keys);
        Assert.Equal(key, Assert.Single(publisher.SimulatedEffects));
        context.ChangeTracker.Clear();
        Assert.Equal(ApplicationAuditCompletionOutboxStatuses.Delivered,
            await context.ApplicationAuditCompletionOutboxEntries.AsNoTracking()
                .Where(item => item.Id == staged.Id).Select(item => item.Status).SingleAsync(cancellationToken));
        _ = await outbox.DispatchReadyAsync(cancellationToken);
        Assert.Equal(2, publisher.Keys.Count);
        Assert.Equal(key, Assert.Single(publisher.SimulatedEffects));
        TestContext.Current.SendDiagnosticMessage("Audit recovery probe passed: rollback, remediation, and idempotent replay.");
    }

    private sealed class RecoveryPublisher : IApplicationAuditCompletionPublisher
    {
        public string Destination => "provider-recovery-probe";

        public List<string> Keys { get; } = [];

        // Models an idempotent destination within this test process only.
        public HashSet<string> SimulatedEffects { get; } = new(StringComparer.Ordinal);

        public ValueTask<ApplicationAuditCompletionPublishResult> PublishAsync(
            ApplicationAuditCompletionMessage message, CancellationToken cancellationToken = default)
        {
            cancellationToken.ThrowIfCancellationRequested();
            Keys.Add(message.IdempotencyKey);
            _ = SimulatedEffects.Add(message.IdempotencyKey);
            return ValueTask.FromResult(ApplicationAuditCompletionPublishResult.Success());
        }
    }

    private static async Task AssertMissingMigrationsAsync(DbContext context, CancellationToken cancellationToken)
    {
        InvalidOperationException exception = await Assert.ThrowsAsync<InvalidOperationException>(
            () => context.Database.MigrateAsync(cancellationToken));
        Assert.Contains("MigrationsNotFound", exception.Message, StringComparison.Ordinal);
    }

    private static SqlConnectionStringBuilder AssertSecureConnection(string connectionString)
    {
        SqlConnectionStringBuilder builder = new() { ConnectionString = connectionString };
        Assert.False(builder.TrustServerCertificate);
        Assert.NotEqual(SqlConnectionEncryptOption.Optional, builder.Encrypt);
        return builder;
    }

    private static ServiceProvider CreateServices(string provider, string? connectionString)
    {
        Dictionary<string, string?> values = new()
        {
            ["ProjectTemplate:DataAccess:Provider"] = provider,
            ["ProjectTemplate:DataAccess:Auditing:Enabled"] = "true",
            ["ProjectTemplate:DataAccess:Auditing:StorageMode"] = "Local"
        };
        if (connectionString is not null)
        {
            values["ProjectTemplate:DataAccess:ConnectionStringName"] = "ProbeDatabase";
            values["ConnectionStrings:ProbeDatabase"] = connectionString;
        }
        ConfigurationManager configuration = new();
        _ = configuration.AddInMemoryCollection(values);
        ServiceCollection services = new();
        services.AddLogging();
        services.AddSingleton<IConfiguration>(configuration);
        services.AddApplicationInfrastructureDataAccess(configuration);
        return services.BuildServiceProvider();
    }

    private static async Task VerifyMaterializationAsync(IServiceProvider services, ApplicationDbContext context,
        CancellationToken cancellationToken)
    {
        DateTime timestamp = new DateTime(2026, 7, 18, 12, 0, 0, 123, DateTimeKind.Utc).AddTicks(4567);
        ExternalLoginAccount account = new()
        {
            LocalUserId = Guid.NewGuid(),
            ProviderName = "GitHub",
            ProviderUserId = "CaseSensitive-é",
            CreatedOnUtc = timestamp,
            DisplayName = "Synthetic only",
            Email = "synthetic@example.invalid"
        };
        _ = context.ExternalLoginAccounts.Add(account);
        _ = await context.SaveChangesAsync(cancellationToken);
        ApplicationMutationAuditReceipt receipt = Assert.IsType<ApplicationMutationAuditReceipt>(
            services.GetRequiredService<IApplicationMutationAuditReceiptAccessor>().LastCompletedReceipt);
        byte[] expectedKey = ExternalLoginIdentityKey.Create(context.Database.ProviderName, account.ProviderName, account.ProviderUserId);
        context.ChangeTracker.Clear();
        ExternalLoginAccount persisted = await context.ExternalLoginAccounts.SingleAsync(x => x.Id == account.Id, cancellationToken);
        Assert.Equal(timestamp.Ticks - (timestamp.Ticks % TimeSpan.TicksPerMillisecond), persisted.CreatedOnUtc.Ticks);
        Assert.Equal(expectedKey, context.Entry(persisted).Property<byte[]>(ExternalLoginIdentityKey.PropertyName).CurrentValue);
        List<AuditRecord> records = await context.AuditRecords.AsNoTracking()
            .Where(record => record.MutationBatchId == receipt.MutationBatchId).ToListAsync(cancellationToken);
        Assert.NotEmpty(records);
        Assert.All(records, record =>
        {
            Assert.Equal(0, record.ModifiedOnUtc.Ticks % TimeSpan.TicksPerMillisecond);
            Assert.DoesNotContain("ProviderIdentityKey", record.CurrentValues, StringComparison.Ordinal);
            Assert.DoesNotContain("synthetic@example.invalid", record.CurrentValues, StringComparison.Ordinal);
        });
        IApplicationMutationManifestVerifier verifier = services.GetRequiredService<IApplicationMutationManifestVerifier>();
        Assert.True(verifier.Verify(receipt, records));

        // Persist synthetic v1 JSON payloads without changing production canonicalization or published vectors.
        string batch = Guid.NewGuid().ToString("N");
        const string payload = """{"ordered":["b","a"],"total":12.50,"exponent":1e2,"binary":"AAEC/w=="}""";
        AuditRecord first = new() { MutationBatchId = batch, Entity = "SyntheticA", State = "Added", CurrentValues = payload };
        AuditRecord second = new() { MutationBatchId = batch, Entity = "SyntheticB", State = "Added", CurrentValues = "{}" };
        IApplicationMutationManifestBuilder builder = services.GetRequiredService<IApplicationMutationManifestBuilder>();
        IApplicationMutationManifestHasher hasher = services.GetRequiredService<IApplicationMutationManifestHasher>();
        ApplicationMutationManifest manifest = builder.Build([first, second]);
        ApplicationMutationAuditReceipt syntheticReceipt = new(batch, 2, "Committed", DateTimeOffset.UtcNow,
            hasher.ComputeHash(manifest), hasher.Algorithm, ApplicationMutationManifest.CurrentSchemaVersion);
        context.AuditRecords.AddRange(first, second);
        _ = await context.SaveChangesAsync(cancellationToken);
        context.ChangeTracker.Clear();
        List<AuditRecord> retained = await context.AuditRecords.AsNoTracking()
            .Where(record => record.MutationBatchId == batch).OrderByDescending(record => record.Entity).ToListAsync(cancellationToken);
        Assert.Equal(2, retained.Count);
        Assert.True(verifier.Verify(syntheticReceipt, retained));
        AuditRecord materialized = Assert.Single(retained, record => record.Entity == "SyntheticA");
        Assert.Equal(payload, materialized.CurrentValues);
        materialized.CurrentValues = payload.Replace("\"b\",\"a\"", "\"a\",\"b\"", StringComparison.Ordinal);
        Assert.False(verifier.Verify(syntheticReceipt, retained));
    }
}
