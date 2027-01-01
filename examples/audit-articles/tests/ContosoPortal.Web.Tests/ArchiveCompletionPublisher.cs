using ContosoPortal.Infrastructure.Data.Auditing;

namespace ContosoPortal.Web.Tests;

// The publisher from docs/articles/audit-completion-outbox.md
public sealed class ArchiveCompletionPublisher(IArchiveClient archive) : IApplicationAuditCompletionPublisher
{
    public string Destination => "accountability-archive";

    public async ValueTask<ApplicationAuditCompletionPublishResult> PublishAsync(
        ApplicationAuditCompletionMessage message,
        CancellationToken cancellationToken = default)
    {
        await archive.SendAsync(message, cancellationToken);
        return ApplicationAuditCompletionPublishResult.Success();
    }
}

/// <summary>
/// The application's own client for the archive.
/// </summary>
public interface IArchiveClient
{
    Task SendAsync(ApplicationAuditCompletionMessage message, CancellationToken cancellationToken);
}
