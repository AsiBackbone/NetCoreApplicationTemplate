namespace ProjectTemplate.Web.Services;

/// <summary>
/// Separates a retryable operation failure from terminal scope creation or cleanup failures.
/// </summary>
internal static class AuditWorkerScope
{
    internal static async Task<Exception?> ExecuteAsync(
        IServiceScopeFactory scopeFactory,
        Func<IServiceProvider, CancellationToken, Task> operation,
        CancellationToken cancellationToken)
    {
        AsyncServiceScope scope = scopeFactory.CreateAsyncScope();
        Exception? operationFailure = null;

        try
        {
            await operation(scope.ServiceProvider, cancellationToken).ConfigureAwait(false);
        }
        catch (Exception exception)
        {
            // Capture the primary failure before disposal can replace it.
            operationFailure = exception;
        }

        try
        {
            await scope.DisposeAsync().ConfigureAwait(false);
        }
        catch (Exception cleanupFailure)
        {
            // Treat cleanup failures as terminal, including unexpected cancellation during disposal.
            // The host must see both the operation and all DI disposal failures when both occur.
            throw operationFailure is null
                ? new AggregateException("Audit worker scope cleanup failed.", cleanupFailure)
                : new AggregateException("Audit worker operation and scope cleanup failed.", operationFailure, cleanupFailure);
        }

        return operationFailure;
    }
}
