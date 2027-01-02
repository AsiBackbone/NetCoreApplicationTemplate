using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Logging.Abstractions;
using ProjectTemplate.Infrastructure.Data.Auditing;
using ProjectTemplate.Web.Services;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Separates an unrequested dependency cancellation from normal host shutdown.
/// An unexpected cancellation must not be logged and retried forever.
/// </summary>
public sealed class AuditHostedServiceUnexpectedCancellationTests
{
    [Fact]
    public async Task Outbox_UnrequestedCancellation_FaultsExecutionWithoutRetry()
    {
        var dispatcher = new CancelledDispatcher();
        using ServiceProvider provider = new ServiceCollection()
            .AddSingleton<IApplicationAuditCompletionOutboxDispatcher>(dispatcher)
            .BuildServiceProvider();
        using var service = new ApplicationAuditCompletionOutboxHostedService(
            provider.GetRequiredService<IServiceScopeFactory>(),
            Microsoft.Extensions.Options.Options.Create(new ApplicationAuditCompletionOutboxOptions()),
            TimeProvider.System,
            NullLogger<ApplicationAuditCompletionOutboxHostedService>.Instance);

        await service.StartAsync(TestContext.Current.CancellationToken);
        Assert.NotNull(service.ExecuteTask);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            service.ExecuteTask.WaitAsync(TestContext.Current.CancellationToken));
        Assert.Equal(1, dispatcher.Calls);
    }

    [Fact]
    public async Task Reconciliation_UnrequestedCancellation_FaultsExecutionWithoutRetry()
    {
        var reconciler = new CancelledReconciler();
        using ServiceProvider provider = new ServiceCollection()
            .AddSingleton<IApplicationAuditReconciler>(reconciler)
            .BuildServiceProvider();
        using var service = new ApplicationAuditReconciliationHostedService(
            provider.GetRequiredService<IServiceScopeFactory>(),
            Microsoft.Extensions.Options.Options.Create(new ApplicationAuditReconciliationOptions()),
            TimeProvider.System,
            NullLogger<ApplicationAuditReconciliationHostedService>.Instance);

        await service.StartAsync(TestContext.Current.CancellationToken);
        Assert.NotNull(service.ExecuteTask);
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() =>
            service.ExecuteTask.WaitAsync(TestContext.Current.CancellationToken));
        Assert.Equal(1, reconciler.Calls);
    }

    private sealed class CancelledDispatcher : IApplicationAuditCompletionOutboxDispatcher
    {
        public int Calls { get; private set; }

        public Task<ApplicationAuditCompletionDispatchSummary> DispatchReadyAsync(
            CancellationToken cancellationToken = default)
        {
            Calls++;
            return Task.FromCanceled<ApplicationAuditCompletionDispatchSummary>(new CancellationToken(true));
        }
    }

    private sealed class CancelledReconciler : IApplicationAuditReconciler
    {
        public int Calls { get; private set; }

        public Task<ApplicationAuditReconciliationSummary> ReconcileAsync(
            CancellationToken cancellationToken = default)
        {
            Calls++;
            return Task.FromCanceled<ApplicationAuditReconciliationSummary>(new CancellationToken(true));
        }

        public Task<ApplicationAuditReconciliationSummary> GetSummaryAsync(
            CancellationToken cancellationToken = default)
        {
            return Task.FromResult(ApplicationAuditReconciliationMetrics.DisabledSummary);
        }

        public Task<IReadOnlyList<ApplicationAuditReconciliationFindingItem>> QueryFindingsAsync(
            ApplicationAuditReconciliationQuery request,
            CancellationToken cancellationToken = default)
        {
            return Task.FromResult<IReadOnlyList<ApplicationAuditReconciliationFindingItem>>([]);
        }

        public Task<ApplicationAuditReconciliationRemediationItem> RecordRemediationAsync(
            Guid findingId,
            ApplicationAuditReconciliationRemediationRequest request,
            CancellationToken cancellationToken = default)
        {
            throw new NotSupportedException();
        }
    }
}
