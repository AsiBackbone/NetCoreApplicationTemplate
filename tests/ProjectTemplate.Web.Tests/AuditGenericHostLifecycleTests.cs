using Microsoft.Extensions.DependencyInjection;
using Microsoft.Extensions.Hosting;
using ProjectTemplate.Infrastructure.Data.Auditing;
using ProjectTemplate.Web.Services;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Exercises the real generic host rather than calling BackgroundService methods in isolation.
/// </summary>
public sealed class AuditGenericHostLifecycleTests
{
    private static readonly TimeSpan _testTimeout = TimeSpan.FromSeconds(15);

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task StopHost_UnhandledWorkerFailure_PropagatesThroughHost(bool useRunAsync)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        timeout.CancelAfter(_testTimeout);
        CancellationToken token = timeout.Token;
        var worker = new FailingWorker();
        IHost host = CreateHost(services => services.AddSingleton<IHostedService>(worker));
        IHostApplicationLifetime lifetime = host.Services.GetRequiredService<IHostApplicationLifetime>();
        var started = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var stopping = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        using CancellationTokenRegistration startedRegistration = lifetime.ApplicationStarted.Register(() => started.TrySetResult());
        using CancellationTokenRegistration stoppingRegistration = lifetime.ApplicationStopping.Register(() => stopping.TrySetResult());

        if (useRunAsync)
        {
            // RunAsync owns host disposal. Do not dispose it a second time.
            Task run = host.RunAsync(token);
            try
            {
                await started.Task.WaitAsync(token);
                worker.Release.TrySetResult();
                InvalidOperationException failure = await Assert.ThrowsAsync<InvalidOperationException>(() => run.WaitAsync(token));
                Assert.Same(worker.Failure, failure);
                Assert.True(stopping.Task.IsCompletedSuccessfully);
            }
            finally
            {
                worker.Release.TrySetResult();
                if (!run.IsCompleted)
                {
                    lifetime.StopApplication();
                    await run.WaitAsync(token);
                }
            }
        }
        else
        {
            using (host)
            {
                await host.StartAsync(token);
                worker.Release.TrySetResult();
                await stopping.Task.WaitAsync(token);
                InvalidOperationException failure = await Assert.ThrowsAsync<InvalidOperationException>(() => host.StopAsync(token));
                Assert.Same(worker.Failure, failure);
            }
        }
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task AuditWorker_TransientFailureRecovers_ThenHostCancellationStopsNormally(bool reconciliation)
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        timeout.CancelAfter(_testTimeout);
        CancellationToken token = timeout.Token;
        var dependency = new RecoveringAuditDependency();
        IHost host = CreateHost(services =>
        {
            services.AddSingleton(TimeProvider.System);
            services.AddSingleton<IApplicationAuditCompletionOutboxDispatcher>(dependency);
            services.AddSingleton<IApplicationAuditReconciler>(dependency);
            if (reconciliation)
            {
                services.Configure<ApplicationAuditReconciliationOptions>(options =>
                {
                    options.Interval = TimeSpan.FromMilliseconds(1);
                    options.MaximumCycleRetryDelay = TimeSpan.FromMilliseconds(2);
                });
                services.AddHostedService<ApplicationAuditReconciliationHostedService>();
            }
            else
            {
                services.Configure<ApplicationAuditCompletionOutboxOptions>(options =>
                {
                    options.PollInterval = TimeSpan.FromMilliseconds(1);
                    options.MaximumCycleRetryDelay = TimeSpan.FromMilliseconds(2);
                });
                services.AddHostedService<ApplicationAuditCompletionOutboxHostedService>();
            }
        });
        using var stop = CancellationTokenSource.CreateLinkedTokenSource(token);
        Task run = host.RunAsync(stop.Token);
        try
        {
            await dependency.Recovered.Task.WaitAsync(token);
            Assert.Equal(3, dependency.Calls);
            await stop.CancelAsync();
            await run.WaitAsync(token);
            Assert.True(dependency.Cancelled.Task.IsCompletedSuccessfully);
            Assert.Equal(3, dependency.Calls);
        }
        finally
        {
            await stop.CancelAsync();
            await run.WaitAsync(token);
        }
    }

    [Fact]
    public async Task StopAsync_ShutdownTimeout_CancelsUnfinishedStopOperation()
    {
        using var timeout = CancellationTokenSource.CreateLinkedTokenSource(TestContext.Current.CancellationToken);
        timeout.CancelAfter(_testTimeout);
        CancellationToken token = timeout.Token;
        var worker = new SlowStopWorker();
        using IHost host = CreateHost(services => services.AddSingleton<IHostedService>(worker), TimeSpan.FromMilliseconds(100));
        await host.StartAsync(token);

        _ = await Assert.ThrowsAnyAsync<OperationCanceledException>(() => host.StopAsync(token).WaitAsync(token));

        Assert.True(worker.StopTokenCancelled);
        Assert.False(token.IsCancellationRequested);
    }

    private static IHost CreateHost(Action<IServiceCollection> configure, TimeSpan? shutdownTimeout = null)
    {
        HostApplicationBuilder builder = Host.CreateApplicationBuilder(new HostApplicationBuilderSettings
        {
            DisableDefaults = true
        });
        builder.Services.AddLogging();
        builder.Services.Configure<HostOptions>(options =>
        {
            options.BackgroundServiceExceptionBehavior = BackgroundServiceExceptionBehavior.StopHost;
            options.ShutdownTimeout = shutdownTimeout ?? TimeSpan.FromSeconds(5);
        });
        configure(builder.Services);
        return builder.Build();
    }

    private sealed class FailingWorker : BackgroundService
    {
        public TaskCompletionSource Release { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public InvalidOperationException Failure { get; } = new("Synthetic terminal worker failure.");

        protected override async Task ExecuteAsync(CancellationToken stoppingToken)
        {
            await Release.Task.WaitAsync(stoppingToken);
            throw Failure;
        }
    }

    private sealed class SlowStopWorker : IHostedService
    {
        public bool StopTokenCancelled { get; private set; }

        public Task StartAsync(CancellationToken cancellationToken)
        {
            return Task.CompletedTask;
        }

        public async Task StopAsync(CancellationToken cancellationToken)
        {
            try
            {
                await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
            }
            finally
            {
                StopTokenCancelled = cancellationToken.IsCancellationRequested;
            }
        }
    }

    private sealed class RecoveringAuditDependency : IApplicationAuditCompletionOutboxDispatcher, IApplicationAuditReconciler
    {
        private int _calls;

        public int Calls => Volatile.Read(ref _calls);

        public TaskCompletionSource Recovered { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public TaskCompletionSource Cancelled { get; } = new(TaskCreationOptions.RunContinuationsAsynchronously);

        public async Task<ApplicationAuditCompletionDispatchSummary> DispatchReadyAsync(CancellationToken cancellationToken = default)
        {
            await ExecuteCycleAsync(cancellationToken);
            return new(true, 0, 0, 0, 0, 0, 0);
        }

        public async Task<ApplicationAuditReconciliationSummary> ReconcileAsync(CancellationToken cancellationToken = default)
        {
            await ExecuteCycleAsync(cancellationToken);
            return ApplicationAuditReconciliationMetrics.DisabledSummary;
        }

        public Task<ApplicationAuditReconciliationSummary> GetSummaryAsync(CancellationToken cancellationToken = default)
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

        private async Task ExecuteCycleAsync(CancellationToken cancellationToken)
        {
            switch (Interlocked.Increment(ref _calls))
            {
                case 1:
                    throw new InvalidOperationException("Synthetic transient dependency failure.");
                case 2:
                    return;
                default:
                    Recovered.TrySetResult();
                    try
                    {
                        await Task.Delay(Timeout.InfiniteTimeSpan, cancellationToken);
                    }
                    finally
                    {
                        if (cancellationToken.IsCancellationRequested)
                        {
                            Cancelled.TrySetResult();
                        }
                    }

                    break;
            }
        }
    }
}
