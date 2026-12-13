# Slice 2.5 Plan — Reliability & Test Hardening

> **Status:** Complete  
> **Scope:** Cross-cutting hardening across `rivendell-forge-identity` (Go), `rivendell-forge-smiths` (Rust), and `rivendell-forge-docs`.

## 1. Goals

1. **Transactional Outbox (`identity` & `smiths`):** Eliminate the Postgres-to-NATS dual-write window by atomically persisting outbound Protobuf events into an `outbox_events` table inside each service's existing `UnitOfWork` transaction, and publishing them asynchronously via a background relay using `FOR UPDATE SKIP LOCKED`.
2. **Dead-Letter & Poison-Message Handling (`smiths`):** Route unrecoverable decode errors ("poison pills") and exhausted retries (`max_deliver`) to a dedicated **`FORGE_DLQ`** NATS JetStream stream (`forge.dlq.>`) with diagnostic headers, backed by automated unit and integration tests.
3. **Testcontainers Evaluation:** Assess `testcontainers-go` and `testcontainers-rs` against rootless Podman on this workstation (socket availability, cold-start latency, dependency/compile footprint, CI vs. local trade-offs) and document a recommendation in `dev/testcontainers-evaluation.md`.

## 2. Transactional Outbox Design

### Shared Table Schema (`identity.outbox_events` & `smiths.outbox_events`)

```sql
CREATE TABLE IF NOT EXISTS outbox_events (
    id              BIGSERIAL PRIMARY KEY,
    event_id        UUID NOT NULL UNIQUE,
    subject         TEXT NOT NULL,
    correlation_id  TEXT NOT NULL DEFAULT '',
    payload         BYTEA NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    published_at    TIMESTAMPTZ NULL,
    attempts        INTEGER NOT NULL DEFAULT 0,
    last_error      TEXT NULL,
    next_attempt_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_outbox_events_pending
    ON outbox_events (next_attempt_at, id)
    WHERE published_at IS NULL;
```

### Hexagonal Isolation & Relay Semantics

- **Zero Protobuf/NATS imports in `domain/` and `app/`:**
  - **Go (`identity`):** Add `Events EventPublisher` directly inside `app.TxRepositories`. `IdentityService` calls `repos.Events.Publish*` *inside* `uow.WithinTx(...)`. The Postgres `UnitOfWork` binds an `OutboxEventWriter` that marshals domain events using the NATS Protobuf codec and inserts into `outbox_events` within the same `pgx.Tx`.
  - **Rust (`smiths`):** Add `enqueue_event(&mut self, event: OutboundSmithEvent)` directly onto `domain::ports::SmithTx`. Both `SmithService` and `IdentitySyncService` enqueue events *before* `tx.commit().await?`, eliminating the post-commit dual-write and silent drop window.
- **Background Outbox Relay:**
  - Uses a short fallback poll interval (default `250ms`) plus an immediate non-blocking wakeup signal on transaction commit so local end-to-end latency remains milliseconds.
  - Locks pending batches with `SELECT ... FROM outbox_events WHERE published_at IS NULL AND next_attempt_at <= NOW() ORDER BY id ASC LIMIT $1 FOR UPDATE SKIP LOCKED`.
  - Publishes raw Protobuf bytes to NATS JetStream with `Nats-Msg-Id = event_id`, `X-Event-Type = subject`, and `X-Correlation-Id = correlation_id` (if non-empty).
  - On publish success: marks `published_at = NOW(), last_error = NULL`.
  - On publish failure: increments `attempts`, records `last_error`, and schedules `next_attempt_at` with bounded exponential backoff (`1s`, `2s`, `4s`, ... capped at `30s`).
  - JetStream `Nats-Msg-Id` deduplication guarantees idempotent delivery if a crash occurs between NATS publish and Postgres commit.

## 3. JetStream Dead-Letter & Poison-Message Handling (`smiths`)

- **Stream:** `FORGE_DLQ` (`subjects: ["forge.dlq.>"]`, file storage).
- **DLQ Subject Convention:** `forge.dlq.smiths.<original_subject>` (e.g., `forge.dlq.smiths.forge.identity.v1.created`).
- **Diagnostic Headers:**
  - `Nats-Msg-Id`: `<original-msg-id-or-generated-uuid>` (ensures idempotent DLQ writes)
  - `X-DLQ-Original-Subject`: original NATS subject
  - `X-DLQ-Consumer`: consumer name
  - `X-DLQ-Reason`: `decode_error` or `max_deliver_exceeded`
  - `X-DLQ-Error`: concise error description
  - `X-DLQ-Delivery-Count`: JetStream delivery attempt count
  - `X-Correlation-Id`: forwarded from original message if present
- **Consumer Policy (`smiths`):**
  - `max_deliver`: configurable via `NATS_MAX_DELIVER` (default `5`).
  - `nak_delay`: configurable via `NATS_NAK_DELAY_MS` (default `2000` ms).
  - **Decode error (poison pill):** Publish raw payload to `FORGE_DLQ` (`reason=decode_error`), then `AckKind::Term` (if DLQ publish fails, `Nak` so no message is lost).
  - **Handler error (transient):** If `delivered >= max_deliver`, publish raw payload to `FORGE_DLQ` (`reason=max_deliver_exceeded`), then `AckKind::Term`; otherwise `AckKind::Nak(Some(nak_delay))`.

## 4. Verification Checklist

- [x] `rivendell-forge-identity`: `00002_outbox_events.sql` migration, `sqlc` queries/generated code, `OutboxRelay` with unit tests (backoff, retry, atomic rollback leaves zero outbox rows) + integration test (end-to-end HTTP → `outbox_events` → relay → NATS JetStream).
- [x] `rivendell-forge-smiths`: `0002_outbox_events.sql` migration, `SmithTx::enqueue_event`, `OutboxRelay` with unit tests + `FORGE_DLQ` consumer hardening with unit & integration tests (poison-pill decode failure + `max_deliver` retry exhaustion).
- [x] `rivendell-forge-docs`: `dev/testcontainers-evaluation.md`, updated `architecture-proposal.md`, `progress-log.md`, and `retrospectives.md`.
