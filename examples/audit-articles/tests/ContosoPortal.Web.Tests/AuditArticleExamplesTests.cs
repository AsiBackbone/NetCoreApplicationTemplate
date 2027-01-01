using System.Diagnostics;
using ContosoPortal.Infrastructure.Data;
using ContosoPortal.Infrastructure.Data.Auditing;
using ContosoPortal.Infrastructure.Data.Entities;
using ContosoPortal.Infrastructure.Data.Extensions;
using ContosoPortal.Infrastructure.Data.Options;
using ContosoPortal.Web.Extensions;
using Microsoft.AspNetCore.Builder;
using Microsoft.EntityFrameworkCore;
using Microsoft.EntityFrameworkCore.Infrastructure;
using Microsoft.Extensions.Configuration;
using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using Microsoft.Extensions.Options;

namespace ContosoPortal.Web.Tests;

/// <summary>
/// Runs the C# examples from the audit articles. Each example appears here exactly as in its article, and
/// eng/Test-ArticleExamples.ps1 fails when the two differ.
/// </summary>
public sealed class AuditArticleExamplesTests : IDisposable
{
    private readonly string _databasePath = Path.Combine(Path.GetTempPath(), $"audit-articles-{Guid.NewGuid():N}.db");

    public void Dispose()
    {
        File.Delete(_databasePath);
    }

    [Fact]
    public async Task AccountabilityIntegration_RecordsContext_ProtectsValues_AndVerifiesTheBatch()
    {
        CancellationToken cancellationToken = TestContext.Current.CancellationToken;
        ServiceCollection services = new();
        AccountabilityArticle.AddAuditedTransactions(services, CreateConfiguration());
        AccountabilityArticle.AddValuePolicy(services);
        services.AddScoped<IApplicationAuditContextAccessor, ArticleAuditContextAccessor>();
        await using ServiceProvider provider = await BuildProviderAsync(services, cancellationToken);
        await using AsyncServiceScope scope = provider.CreateAsyncScope();
        ApplicationDbContext dbContext = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();

        ApplicationAuditedTransactionResult result = await AccountabilityArticle.SaveOrderAsync(
            scope.ServiceProvider.GetRequiredService<IApplicationAuditedTransaction>(),
            new Order { Customer = "Ada" },
            cancellationToken);

        Assert.True(result.CommittedByCoordinator);
        ApplicationMutationAuditReceipt receipt = Assert.IsType<ApplicationMutationAuditReceipt>(result.AuditReceipt);
        OrderAuditCompletion completion = await dbContext.Set<OrderAuditCompletion>().SingleAsync(cancellationToken);
        Assert.Equal(receipt.MutationBatchId, completion.MutationBatchId);
        Assert.Equal(receipt.MutationManifestHash, completion.ManifestHash);
        Assert.Equal(receipt.MutationManifestAlgorithm, completion.ManifestAlgorithm);

        AuditRecord record = await dbContext.AuditRecords.SingleAsync(
            auditRecord => auditRecord.MutationBatchId == receipt.MutationBatchId,
            cancellationToken);
        Assert.Equal("user-123", record.ActorId);
        Assert.Equal("operation-456", record.OperationExecutionId);
        Assert.Equal("decision-abc", record.DecisionAuditRecordId);
        Assert.Contains(nameof(Order.Customer), record.CurrentValues, StringComparison.Ordinal);
        Assert.DoesNotContain("Ada", record.CurrentValues, StringComparison.Ordinal);

        IApplicationMutationManifestVerifier verifier =
            scope.ServiceProvider.GetRequiredService<IApplicationMutationManifestVerifier>();
        Assert.True(await AccountabilityArticle.VerifyAsync(dbContext, receipt, verifier, cancellationToken));

        record.CurrentValues = "{}";
        Assert.False(await AccountabilityArticle.VerifyAsync(dbContext, receipt, verifier, cancellationToken));
    }

    [Fact]
    public async Task CompletionOutbox_StagesWithTheOrder_AndDeliversToTheArchive()
    {
        CancellationToken cancellationToken = TestContext.Current.CancellationToken;
        RecordingArchiveClient archive = new();
        ServiceCollection services = new();
        OutboxArticle.AddWebOutbox(services, CreateConfiguration());
        services.AddSingleton<IArchiveClient>(archive);
        services.AddScoped<IApplicationAuditCompletionPublisher, ArchiveCompletionPublisher>();
        await using ServiceProvider provider = await BuildProviderAsync(services, cancellationToken);
        await using AsyncServiceScope scope = provider.CreateAsyncScope();

        ApplicationAuditCompletionOutboxOptions options =
            provider.GetRequiredService<IOptions<ApplicationAuditCompletionOutboxOptions>>().Value;
        Assert.Equal("accountability-archive", options.DefaultDestination);

        ApplicationAuditedTransactionResult result = await OutboxArticle.SaveOrderAsync(
            scope.ServiceProvider.GetRequiredService<IApplicationAuditedTransaction>(),
            scope.ServiceProvider.GetRequiredService<IApplicationAuditCompletionOutbox>(),
            new Order { Customer = "Ada" },
            cancellationToken);
        Assert.Empty(archive.Messages);

        ApplicationAuditCompletionDispatchSummary summary = await scope.ServiceProvider
            .GetRequiredService<IApplicationAuditCompletionOutboxDispatcher>()
            .DispatchReadyAsync(cancellationToken);

        Assert.Equal(1, summary.DeliveredCount);
        ApplicationAuditCompletionMessage message = Assert.Single(archive.Messages);
        Assert.Equal(result.AuditReceipt?.MutationBatchId, message.MutationBatchId);
    }

    [Fact]
    public async Task CompletionOutbox_InfrastructureOnly_HasNoHostedLoop()
    {
        ServiceCollection services = new();
        OutboxArticle.AddInfrastructureOutbox(services, CreateConfiguration());
        await using ServiceProvider provider = await BuildProviderAsync(services, TestContext.Current.CancellationToken);
        await using AsyncServiceScope scope = provider.CreateAsyncScope();

        Assert.NotNull(scope.ServiceProvider.GetRequiredService<IApplicationAuditCompletionOutbox>());
        Assert.NotNull(scope.ServiceProvider.GetRequiredService<IApplicationAuditCompletionOutboxDispatcher>());
        Assert.NotNull(scope.ServiceProvider.GetRequiredService<IApplicationAuditCompletionOutboxQuery>());
        Assert.Empty(provider.GetServices<IHostedService>());
    }

    [Fact]
    public async Task Reconciliation_FindsAMissingCompletion_AndRecordsItsRemediation()
    {
        CancellationToken cancellationToken = TestContext.Current.CancellationToken;
        WebApplicationBuilder builder = WebApplication.CreateBuilder();
        builder.Services.AddApplicationInfrastructureDataAccess(CreateConfiguration());
        // Reconcile an hour from now, after the completion grace period.
        builder.Services.AddSingleton<TimeProvider>(new LaterTimeProvider(TimeSpan.FromHours(1)));
        ReconciliationArticle.AddReconciliation(builder);
        await using ServiceProvider provider = await BuildProviderAsync(builder.Services, cancellationToken);
        await using AsyncServiceScope scope = provider.CreateAsyncScope();
        ApplicationDbContext dbContext = scope.ServiceProvider.GetRequiredService<ApplicationDbContext>();
        IApplicationAuditReconciler reconciler = scope.ServiceProvider.GetRequiredService<IApplicationAuditReconciler>();

        // A plain save leaves audit records without a completion.
        dbContext.Add(new Order { Customer = "Ada" });
        await dbContext.SaveChangesAsync(cancellationToken);

        ApplicationAuditReconciliationSummary summary =
            await ReconciliationArticle.ReconcileAsync(reconciler, cancellationToken);
        Assert.Equal(1, summary.MissingCompletionCount);

        ApplicationAuditReconciliationFindingItem finding = Assert.Single(
            await reconciler.QueryFindingsAsync(new ApplicationAuditReconciliationQuery(), cancellationToken));
        await ReconciliationArticle.RecordRemediationAsync(reconciler, finding.Id, cancellationToken);

        finding = Assert.Single(
            await reconciler.QueryFindingsAsync(new ApplicationAuditReconciliationQuery(), cancellationToken));
        Assert.Equal(ApplicationAuditReconciliationRemediationStatuses.Resolved, finding.RemediationStatus);
    }

    [Fact]
    public async Task StateIsolation_ReturnsTheReceiptOfEachContext()
    {
        CancellationToken cancellationToken = TestContext.Current.CancellationToken;
        ServiceCollection services = new();
        services.AddApplicationInfrastructureDataAccess(CreateConfiguration());
        await using ServiceProvider provider = await BuildProviderAsync(services, cancellationToken);
        await using AsyncServiceScope scope = provider.CreateAsyncScope();

        (ApplicationMutationAuditReceipt? first, ApplicationMutationAuditReceipt? second) =
            await IsolationArticle.SaveTwoContextsAsync(
                new OrderAddingFactory(scope.ServiceProvider.GetRequiredService<IDbContextFactory<ApplicationDbContext>>()),
                scope.ServiceProvider.GetRequiredService<IApplicationMutationAuditReceiptRegistry>(),
                cancellationToken);

        Assert.NotNull(first);
        Assert.NotNull(second);
        Assert.NotEqual(first.MutationBatchId, second.MutationBatchId);
    }

    private IConfiguration CreateConfiguration()
    {
        return new ConfigurationBuilder()
            .AddInMemoryCollection(new Dictionary<string, string?>
            {
                ["ConnectionStrings:ApplicationDatabase"] = $"Data Source={_databasePath};Pooling=False",
                [$"{DataAccessOptions.SectionName}:Provider"] = "Sqlite",
                [$"{DataAccessOptions.SectionName}:ConnectionStringName"] = "ApplicationDatabase",
                [$"{DataAccessOptions.SectionName}:Auditing:Enabled"] = "true",
                [$"{DataAccessOptions.SectionName}:Auditing:StorageMode"] = "Local"
            })
            .Build();
    }

    private static async Task<ServiceProvider> BuildProviderAsync(
        IServiceCollection services,
        CancellationToken cancellationToken)
    {
        services.AddLogging();
        services.ConfigureDbContext<ApplicationDbContext>(options =>
            options.ReplaceService<IModelCustomizer, OrderModelCustomizer>());

        ServiceProvider provider = services.BuildServiceProvider(validateScopes: true);
        await using AsyncServiceScope scope = provider.CreateAsyncScope();
        await scope.ServiceProvider.GetRequiredService<ApplicationDbContext>().Database.EnsureCreatedAsync(cancellationToken);
        return provider;
    }

    // docs/articles/audit-accountability-integration.md
    private static class AccountabilityArticle
    {
        public static ApplicationAuditContext CreateContext()
        {
            // Begin example audit-accountability-integration.md:1
            ApplicationAuditContext context = new(
                actorId: "user-123",
                actorType: ApplicationAuditActorTypes.Human,
                actorDisplayName: "User 123",
                operationExecutionId: "operation-456",
                executionAttemptId: "attempt-1",
                correlationId: "correlation-789",
                traceId: Activity.Current?.TraceId.ToString(),
                spanId: Activity.Current?.SpanId.ToString(),
                decisionAuditRecordId: "decision-abc");
            // End example
            return context;
        }

        public static async Task<bool> VerifyAsync(
            ApplicationDbContext dbContext,
            ApplicationMutationAuditReceipt receipt,
            IApplicationMutationManifestVerifier manifestVerifier,
            CancellationToken cancellationToken)
        {
            // Begin example audit-accountability-integration.md:2
            IReadOnlyCollection<AuditRecord> retainedBatch = await dbContext.AuditRecords
                .Where(record => record.MutationBatchId == receipt.MutationBatchId)
                .ToListAsync(cancellationToken);

            bool corresponds = manifestVerifier.Verify(receipt, retainedBatch);
            // End example
            return corresponds;
        }

        public static void AddValuePolicy(IServiceCollection services)
        {
            // Begin example audit-accountability-integration.md:3
            services.AddScoped<IApplicationAuditValuePolicy, ApplicationAuditValuePolicy>();
            // End example
        }

        public static void AddAuditedTransactions(IServiceCollection services, IConfiguration configuration)
        {
            // Begin example audit-accountability-integration.md:4
            services.AddApplicationInfrastructureDataAccess(configuration);
            services.AddApplicationAuditedTransactions();
            // End example
        }

        public static async Task<ApplicationAuditedTransactionResult> SaveOrderAsync(
            IApplicationAuditedTransaction auditedTransaction,
            Order order,
            CancellationToken cancellationToken)
        {
            // Begin example audit-accountability-integration.md:5
            ApplicationAuditedTransactionResult result = await auditedTransaction.ExecuteAsync(
                (dbContext, cancellationToken) =>
                {
                    dbContext.Add(order);
                    return Task.CompletedTask;
                },
                (dbContext, receipt, cancellationToken) =>
                {
                    dbContext.Add(new OrderAuditCompletion
                    {
                        MutationBatchId = receipt.MutationBatchId,
                        ManifestHash = receipt.MutationManifestHash,
                        ManifestAlgorithm = receipt.MutationManifestAlgorithm
                    });
                    return Task.CompletedTask;
                },
                cancellationToken: cancellationToken);
            // End example
            return result;
        }
    }

    // docs/articles/audit-completion-outbox.md
    private static class OutboxArticle
    {
        public static void AddWebOutbox(IServiceCollection services, IConfiguration configuration)
        {
            // Begin example audit-completion-outbox.md:1
            services.AddApplicationDataAccess(configuration);
            services.AddApplicationAuditCompletionOutbox(options =>
            {
                options.DefaultDestination = "accountability-archive";
                options.BatchSize = 25;
                options.MaxRetryAttempts = 5;
            });
            // End example
        }

        public static void AddInfrastructureOutbox(IServiceCollection services, IConfiguration configuration)
        {
            // Begin example audit-completion-outbox.md:2
            services.AddApplicationInfrastructureDataAccess(configuration);
            services.AddApplicationAuditedTransactions();
            services.AddApplicationAuditCompletionOutboxCore();
            // End example
        }

        public static async Task<ApplicationAuditedTransactionResult> SaveOrderAsync(
            IApplicationAuditedTransaction auditedTransaction,
            IApplicationAuditCompletionOutbox completionOutbox,
            Order order,
            CancellationToken cancellationToken)
        {
            // Begin example audit-completion-outbox.md:3
            ApplicationAuditedTransactionResult result = await auditedTransaction.ExecuteAsync(
                (dbContext, cancellationToken) =>
                {
                    dbContext.Add(order);
                    return Task.CompletedTask;
                },
                async (dbContext, receipt, cancellationToken) =>
                {
                    await completionOutbox.StageAsync(
                        dbContext,
                        receipt,
                        destination: "accountability-archive",
                        cancellationToken);
                },
                cancellationToken: cancellationToken);
            // End example
            return result;
        }
    }

    // docs/articles/audit-reconciliation.md
    private static class ReconciliationArticle
    {
        public static void AddReconciliation(WebApplicationBuilder builder)
        {
            // Begin example audit-reconciliation.md:1
            builder.Services.AddApplicationAuditCompletionOutbox();
            builder.Services.AddApplicationAuditReconciliation(options =>
            {
                options.Enabled = true;
                options.RunWorker = true;
                options.Interval = TimeSpan.FromMinutes(5);
                options.MaximumCycleRetryDelay = TimeSpan.FromMinutes(30);
                options.CompletionGracePeriod = TimeSpan.FromMinutes(2);
                options.StalePendingThreshold = TimeSpan.FromMinutes(15);
                options.StaleRetryReadyThreshold = TimeSpan.FromMinutes(15);
                options.HealthWarningFindingCount = 1;
                options.HealthUnhealthyFindingCount = 10;
            });
            // End example
        }

        public static async Task<ApplicationAuditReconciliationSummary> ReconcileAsync(
            IApplicationAuditReconciler reconciler,
            CancellationToken cancellationToken)
        {
            // Begin example audit-reconciliation.md:2
            ApplicationAuditReconciliationSummary summary =
                await reconciler.ReconcileAsync(cancellationToken);
            // End example
            return summary;
        }

        public static async Task RecordRemediationAsync(
            IApplicationAuditReconciler reconciler,
            Guid findingId,
            CancellationToken cancellationToken)
        {
            // Begin example audit-reconciliation.md:3
            await reconciler.RecordRemediationAsync(
                findingId,
                new ApplicationAuditReconciliationRemediationRequest(
                    ActionCode: "DestinationCorrectedAndRequeued",
                    ActorId: "operations-service",
                    EvidenceReference: "incident-2026-0042",
                    ResolveFinding: true),
                cancellationToken);
            // End example
        }
    }

    // docs/articles/dbcontext-audit-state-isolation.md
    private static class IsolationArticle
    {
        public static async Task<(ApplicationMutationAuditReceipt? First, ApplicationMutationAuditReceipt? Second)> SaveTwoContextsAsync(
            IDbContextFactory<ApplicationDbContext> factory,
            IApplicationMutationAuditReceiptRegistry receiptRegistry,
            CancellationToken cancellationToken)
        {
            // Begin example dbcontext-audit-state-isolation.md:1
            await using ApplicationDbContext first = await factory.CreateDbContextAsync(cancellationToken);
            await using ApplicationDbContext second = await factory.CreateDbContextAsync(cancellationToken);

            await first.SaveChangesAsync(cancellationToken);
            await second.SaveChangesAsync(cancellationToken);

            ApplicationMutationAuditReceipt? firstReceipt =
                receiptRegistry.GetLastCompletedReceipt(first);
            ApplicationMutationAuditReceipt? secondReceipt =
                receiptRegistry.GetLastCompletedReceipt(second);
            // End example
            return (firstReceipt, secondReceipt);
        }
    }

    // The articles leave the types below to the application.
    private sealed class Order
    {
        public Guid Id { get; set; } = Guid.NewGuid();

        public string Customer { get; set; } = string.Empty;
    }

    private sealed class OrderAuditCompletion
    {
        public Guid Id { get; set; } = Guid.NewGuid();

        public string MutationBatchId { get; set; } = string.Empty;

        public string ManifestHash { get; set; } = string.Empty;

        public string ManifestAlgorithm { get; set; } = string.Empty;
    }

    private sealed class OrderModelCustomizer(ModelCustomizerDependencies dependencies) : RelationalModelCustomizer(dependencies)
    {
        public override void Customize(ModelBuilder modelBuilder, DbContext context)
        {
            base.Customize(modelBuilder, context);
            modelBuilder.Entity<Order>();
            modelBuilder.Entity<OrderAuditCompletion>();
        }
    }

    private sealed class ApplicationAuditValuePolicy : IApplicationAuditValuePolicy
    {
        public ApplicationAuditValueDecision Evaluate(Type entityType, string propertyName, object? value)
        {
            return propertyName == nameof(Order.Customer)
                ? ApplicationAuditValueDecision.Mask
                : ApplicationAuditValueDecision.Include;
        }
    }

    private sealed class ArticleAuditContextAccessor : IApplicationAuditContextAccessor
    {
        public ApplicationAuditContext Current { get; } = AccountabilityArticle.CreateContext();
    }

    private sealed class RecordingArchiveClient : IArchiveClient
    {
        public List<ApplicationAuditCompletionMessage> Messages { get; } = [];

        public Task SendAsync(ApplicationAuditCompletionMessage message, CancellationToken cancellationToken)
        {
            Messages.Add(message);
            return Task.CompletedTask;
        }
    }

    private sealed class LaterTimeProvider(TimeSpan offset) : TimeProvider
    {
        public override DateTimeOffset GetUtcNow()
        {
            return base.GetUtcNow() + offset;
        }
    }

    /// <summary>
    /// Gives each context an order to save, because the article shows only the saves.
    /// </summary>
    private sealed class OrderAddingFactory(IDbContextFactory<ApplicationDbContext> inner) : IDbContextFactory<ApplicationDbContext>
    {
        public ApplicationDbContext CreateDbContext()
        {
            ApplicationDbContext dbContext = inner.CreateDbContext();
            dbContext.Add(new Order { Customer = "Ada" });
            return dbContext;
        }
    }
}
