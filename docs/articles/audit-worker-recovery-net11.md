# Audit worker recovery and deployment expectations (.NET 11)

The application audit completion outbox and reconciliation workers run in the generic host. They are not the authority for the originating database transaction. A committed audit-completion row remains pending in durable storage until delivery is recorded; stopping the worker does not mean the pending row has been delivered.

## Failure policy

- A normally completed cycle resumes at the configured poll interval. Ordinary dispatch or reconciliation exceptions are logged at Error (event IDs 19100 and 19110) and retried with capped exponential backoff. These errors are operational failures; do not infer delivery success from the worker remaining alive.
- Cancellation requested by the host ends the current cycle. Cancellation *not* requested by the host is propagated rather than misclassified as a transient dependency outage. Resource exhaustion (`OutOfMemoryException`) is not retried in the worker loop.
- Each cycle uses an asynchronous DI scope. Scope creation and cleanup failures are terminal, rather than retryable operation failures. When an operation and cleanup both fail, the worker propagates an aggregate containing the primary operation exception and all cleanup failures. Successful cleanup preserves the original operation retry/cancellation policy.
- Escaping failures are governed by the application's `HostOptions.BackgroundServiceExceptionBehavior`; with the default `StopHost`, the host requests shutdown. In .NET 11 the generic host also propagates the worker exception from `RunAsync`, `StopAsync`, or `WaitForShutdownAsync`; multiple worker failures may be aggregated. The template entry point logs and rethrows unexpected termination. **StopHost is not itself a guarantee that a process supervisor will restart the service, or that a particular exit code will be emitted.** Configure and test process supervision for the actual deployment environment.
- `HostOptions.ShutdownTimeout` bounds the host's graceful shutdown wait. Cancellation-aware external publishers and database calls must observe the stopping token; a timeout cannot safely undo an already-committed external side effect.

## Recovery runbook

1. Alert on repeated 19100/19110 events, stale reconciliation health, growing pending/retry backlog, or dead-letter counts. Inspect the last successful run and storage availability.
2. Restore database and publisher availability. Verify that the outbox records were **persisted before** initiating external delivery; do not manually mark pending records delivered just because a remote call may have succeeded.
3. Before replay, establish the destination's durable idempotency behavior using the persisted `IdempotencyKey`. An ambiguous response or crash after publication but before recording success can result in redelivery. The outbox alone does **not** guarantee exactly-once external effects.
4. Restart or redeploy the host under the deployment supervisor and verify that pending records are retried, successful deliveries transition to delivered, and reconciliation health becomes fresh. Escalate terminal/dead-letter records for explicit investigation and remediation.
5. Confirm transaction rollback, conflicting remediation, and provider-specific behavior in the release validation matrix (SQLite and SQL Server). Do not promote solely on in-memory worker tests.

## Publisher and transaction recovery

Publisher cancellation and resource exhaustion propagate to the worker without changing the pending delivery record or consuming its retry budget. Publishers should return explicit terminal, deferred, or retryable dispositions for known destination outcomes. Other thrown exceptions retain the existing retryable-delivery contract.

If the destination accepts a message but the local acknowledgement write fails, discard the failed dispatch context. Reopen durable storage and replay only with the same persisted idempotency key. The destination must deduplicate that key atomically with its external effect, including across destination restarts and concurrent deliveries. A local outbox does not implement destination deduplication or exactly-once delivery.

Reconciliation owns a transaction unless the caller already owns one. A failed finding write rolls back the owned transaction; an operator must reload the finding before explicitly retrying a conflicted remediation. A lost commit acknowledgement is different from a known rollback: do not automatically repeat remediation after an ambiguous commit without first inspecting the persisted evidence. The current remediation API does not expose a caller-supplied idempotency key.

## Release validation still required for #743

`AuditGenericHostLifecycleTests` exercises the generic host with `StopHost`, transient failures in both audit workers, normal cancellation, and shutdown timeout. `AuditDependencyInjectionDisposalTests` exercises synchronous and asynchronous DI disposal aggregation and preservation of the primary audit-operation exception. Run these tests under the pinned .NET 11 SDK. They do not launch a separate process or verify a deployment supervisor restart.

The outbox branch coverage tests simulate a failed delivery acknowledgement write and reopen file-backed SQLite to replay the persisted key against an idempotent test publisher. Reconciliation tests inject a failure during the second finding insert and a guarded remediation conflict, then verify recovery. These are fault-injection tests, not proof of a real process crash or destination durability. Remaining release validation includes SQL Server equivalents, ambiguous remediation commit outcomes, real deployment restart behavior, and concurrent `ApplicationDbContext` scopes with cleanup failures. Capture event IDs, health transitions, persisted records, process-exit observations, and idempotency evidence. These scenarios must pass before checking off the full release-blocking issue.

Microsoft compatibility references: [generic-host failure propagation](https://learn.microsoft.com/en-us/dotnet/core/compatibility/extensions/11/ihost-runasync-stopasync-throw-backgroundservice-failure) and [DI disposal aggregation](https://learn.microsoft.com/en-us/dotnet/core/compatibility/extensions/11/dependency-injection-disposal-exceptions).
