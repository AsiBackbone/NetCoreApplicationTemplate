using Microsoft.Extensions.DependencyInjection;
using ProjectTemplate.Web.Services;

namespace ProjectTemplate.Web.Tests;

/// <summary>
/// Pins the .NET 11 built-in container cleanup contract used by audit worker scopes.
/// </summary>
public sealed class AuditDependencyInjectionDisposalTests
{
    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task ScopeDisposal_MultipleFailures_StillDisposesEveryCapturedService(bool asynchronous)
    {
        var attempts = new List<string>();
        var firstFailure = new InvalidOperationException("First cleanup failure.");
        var secondFailure = new InvalidOperationException("Second cleanup failure.");
        await using ServiceProvider provider = new ServiceCollection()
            .AddScoped(_ => new FirstResource(attempts, firstFailure))
            .AddScoped(_ => new SuccessfulResource(attempts))
            .AddScoped(_ => new SecondResource(attempts, secondFailure))
            .BuildServiceProvider();
        AsyncServiceScope scope = provider.CreateAsyncScope();
        _ = scope.ServiceProvider.GetRequiredService<FirstResource>();
        _ = scope.ServiceProvider.GetRequiredService<SuccessfulResource>();
        _ = scope.ServiceProvider.GetRequiredService<SecondResource>();

        AggregateException error = asynchronous
            ? await Assert.ThrowsAsync<AggregateException>(() => scope.DisposeAsync().AsTask())
            : Assert.Throws<AggregateException>(scope.Dispose);

        Assert.Equal(["second", "successful", "first"], attempts);
        Assert.Collection(error.Flatten().InnerExceptions,
            exception => Assert.Same(secondFailure, exception),
            exception => Assert.Same(firstFailure, exception));
    }

    [Fact]
    public async Task ScopeDisposal_SingleFailure_PreservesOriginalExceptionInstance()
    {
        var attempts = new List<string>();
        var failure = new InvalidOperationException("Single cleanup failure.");
        await using ServiceProvider provider = new ServiceCollection()
            .AddScoped(_ => new FirstResource(attempts, failure))
            .AddScoped(_ => new SuccessfulResource(attempts))
            .BuildServiceProvider();
        AsyncServiceScope scope = provider.CreateAsyncScope();
        _ = scope.ServiceProvider.GetRequiredService<SuccessfulResource>();
        _ = scope.ServiceProvider.GetRequiredService<FirstResource>();

        InvalidOperationException error = await Assert.ThrowsAsync<InvalidOperationException>(() => scope.DisposeAsync().AsTask());

        Assert.Same(failure, error);
        Assert.Equal(["first", "successful"], attempts);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task AuditWorkerScope_CleanupFailurePreservesOperationAndAllCleanupEvidence(bool failOperation)
    {
        var attempts = new List<string>();
        var operationFailure = new InvalidOperationException("Primary audit operation failed.");
        var firstFailure = new InvalidOperationException("First cleanup failure.");
        var secondFailure = new InvalidOperationException("Second cleanup failure.");
        await using ServiceProvider provider = new ServiceCollection()
            .AddScoped(_ => new FirstResource(attempts, firstFailure))
            .AddScoped(_ => new SuccessfulResource(attempts))
            .AddScoped(_ => new SecondResource(attempts, secondFailure))
            .BuildServiceProvider();

        AggregateException error = await Assert.ThrowsAsync<AggregateException>(() => AuditWorkerScope.ExecuteAsync(
            provider.GetRequiredService<IServiceScopeFactory>(),
            (services, cancellationToken) =>
            {
                _ = services.GetRequiredService<FirstResource>();
                _ = services.GetRequiredService<SuccessfulResource>();
                _ = services.GetRequiredService<SecondResource>();
                return failOperation ? Task.FromException(operationFailure) : Task.CompletedTask;
            },
            TestContext.Current.CancellationToken));

        Assert.Equal(["second", "successful", "first"], attempts);
        System.Collections.ObjectModel.ReadOnlyCollection<Exception> failures = error.Flatten().InnerExceptions;
        Assert.Contains(firstFailure, failures);
        Assert.Contains(secondFailure, failures);
        Assert.Equal(failOperation ? 3 : 2, failures.Count);
        if (failOperation)
        {
            Assert.Contains(operationFailure, failures);
        }
    }

    private abstract class Resource(List<string> attempts, string name, Exception? failure) : IDisposable, IAsyncDisposable
    {
        public void Dispose()
        {
            GC.SuppressFinalize(this);
            attempts.Add(name);
            if (failure is not null)
            {
                throw failure;
            }
        }

        public ValueTask DisposeAsync()
        {
            Dispose();
            return ValueTask.CompletedTask;
        }
    }

    private sealed class FirstResource(List<string> attempts, Exception failure) : Resource(attempts, "first", failure)
    {
    }

    private sealed class SuccessfulResource(List<string> attempts) : Resource(attempts, "successful", null)
    {
    }

    private sealed class SecondResource(List<string> attempts, Exception failure) : Resource(attempts, "second", failure)
    {
    }
}
