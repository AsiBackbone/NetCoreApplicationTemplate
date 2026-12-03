using System.Runtime.ExceptionServices;
using Microsoft.Extensions.Options;
using ProjectTemplate.Infrastructure.Data.Auditing;

namespace ProjectTemplate.Web.Services;

public sealed partial class ApplicationAuditReconciliationHostedService(
    IServiceScopeFactory scopeFactory,
    IOptions<ApplicationAuditReconciliationOptions> options,
    TimeProvider timeProvider,
    ILogger<ApplicationAuditReconciliationHostedService> logger)
    : BackgroundService
{
    private readonly IServiceScopeFactory _scopeFactory =
        scopeFactory ?? throw new ArgumentNullException(nameof(scopeFactory));
    private readonly ApplicationAuditReconciliationOptions _options =
        options?.Value ?? throw new ArgumentNullException(nameof(options));
    private readonly TimeProvider _timeProvider =
        timeProvider ?? throw new ArgumentNullException(nameof(timeProvider));
    private readonly ILogger<ApplicationAuditReconciliationHostedService> _logger =
        logger ?? throw new ArgumentNullException(nameof(logger));

    [LoggerMessage(
        EventId = 19110,
        Level = LogLevel.Error,
        Message = "The audit reconciliation cycle failed and will be retried. ConsecutiveFailureCount: {ConsecutiveFailureCount}; RetryDelaySeconds: {RetryDelaySeconds}.")]
    private static partial void LogReconciliationFailure(
        ILogger logger,
        Exception exception,
        int consecutiveFailureCount,
        double retryDelaySeconds);

    protected override async Task ExecuteAsync(CancellationToken stoppingToken)
    {
        if (!_options.Enabled || !_options.RunWorker)
        {
            return;
        }

        int consecutiveFailureCount = 0;

        while (!stoppingToken.IsCancellationRequested)
        {
            Exception? cycleFailure = await AuditWorkerScope.ExecuteAsync(
                _scopeFactory,
                static async (serviceProvider, cancellationToken) =>
                {
                    IApplicationAuditReconciler reconciler = serviceProvider
                        .GetRequiredService<IApplicationAuditReconciler>();
                    _ = await reconciler.ReconcileAsync(cancellationToken).ConfigureAwait(false);

                    IApplicationAuditCompletionOutboxQuery? outboxQuery = serviceProvider
                        .GetService<IApplicationAuditCompletionOutboxQuery>();
                    if (outboxQuery is not null)
                    {
                        ApplicationAuditCompletionOutboxHealth deliveryHealth = await outboxQuery
                            .GetHealthAsync(cancellationToken)
                            .ConfigureAwait(false);
                        serviceProvider
                            .GetRequiredService<ApplicationAuditReconciliationMetrics>()
                            .UpdateDelivery(deliveryHealth);
                    }
                },
                stoppingToken).ConfigureAwait(false);

            if (cycleFailure is OperationCanceledException && stoppingToken.IsCancellationRequested)
            {
                break;
            }

            // Unrequested cancellation and resource exhaustion are terminal operation failures.
            // Scope creation and cleanup failures escape ExecuteAsync directly.
            if (cycleFailure is OperationCanceledException or OutOfMemoryException)
            {
                ExceptionDispatchInfo.Throw(cycleFailure);
            }

            consecutiveFailureCount = cycleFailure is null
                ? 0
                : Math.Min(consecutiveFailureCount, int.MaxValue - 1) + 1;

            TimeSpan delay = BackgroundServiceRetryDelay.Calculate(
                _options.Interval,
                _options.MaximumCycleRetryDelay,
                consecutiveFailureCount);

            if (cycleFailure is not null)
            {
                LogReconciliationFailure(
                    _logger,
                    cycleFailure,
                    consecutiveFailureCount,
                    delay.TotalSeconds);
            }

            await Task.Delay(delay, _timeProvider, stoppingToken).ConfigureAwait(false);
        }
    }
}
