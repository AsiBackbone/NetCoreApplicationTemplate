# Audit worker recovery and deployment expectations (.NET 11)

The application audit completion outbox and reconciliation workers run in the generic host. They are not the authority for the originating database transaction. A committed audit-completion row remains pending in durable storage until delivery is recorded; stopping the worker does not mean the pending row has been delivered.

## Failure policy

- A normally completed cycle resumes at the configured poll interval. Ordinary dispatch or reconciliation exceptions are logged at Error (event IDs 19100 and 19110) and retried with capped exponential backoff. These errors are operational failures; do not infer delivery success from the worker remaining alive.
- Cancellation requested by the host ends the current cycle. Cancellation *not* requested by the host is propagated rather than misclassified as a transient dependency outage. Resource exhaustion (`OutOfMemoryException`) is not retried in the worker loop.
- Escaping failures are governed by the application's `HostOptions.BackgroundServiceExceptionBehavior`; with the default `StopHost`, the host requests shutdown. **StopHost is not itself a guarantee that a process supervisor will restart the service, or that a particular exit code will be emitted.** Configure and test process supervision for the actual deployment environment.
- `HostOptions.ShutdownTimeout` bounds the host's graceful shutdown wait. Cancellation-aware external publishers and database calls must observe the stopping token; a timeout cannot safely undo an already-committed external side effect.

## Recovery runbook

1. Alert on repeated 19100/19110 events, stale reconciliation health, growing pending/retry backlog, or dead-letter counts. Inspect the last successful run and storage availability.
2. Restore database and publisher availability. Verify that the outbox records were **persisted before** initiating external delivery; do not manually mark pending records delivered just because a remote call may have succeeded.
3. Before replay, establish the destination's durable idempotency behavior using the persisted `IdempotencyKey`. An ambiguous response or crash after publication but before recording success can result in redelivery. The outbox alone does **not** guarantee exactly-once external effects.
4. Restart or redeploy the host under the deployment supervisor and verify that pending records are retried, successful deliveries transition to delivered, and reconciliation health becomes fresh. Escalate terminal/dead-letter records for explicit investigation and remediation.
5. Confirm transaction rollback, conflicting remediation, and provider-specific behavior in the release validation matrix (SQLite and SQL Server). Do not promote solely on in-memory worker tests.

## Release validation still required for #743

Exercise a *real* generic host with configured failure behavior, cancellation, and shutdown timeouts. In addition to SQLite and SQL Server integration runs, simulate crashes around the publisher acknowledgment boundary, conflicting remediation, rollback during reconciliation, multiple failing DI disposals, and concurrent `ApplicationDbContext` scopes. Capture event IDs, health transitions, persisted records, process-exit observations, and idempotency evidence. These scenarios must pass before checking off the full release-blocking issue.
