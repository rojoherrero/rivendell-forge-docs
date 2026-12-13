# ADR 0006: Go Service Baseline Stack and Testing Strategy

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Before implementing Slice 1 (`rivendell-forge-identity` in Go), we need consistent, lightweight defaults for HTTP routing, logging, PostgreSQL access, schema migrations, and testing that align with our slim `scratch`/`distroless` container goal ([ADR 0004](0004-local-infra-and-messaging-reliability.md)) and Pragmatic Hexagonal Architecture ([ADR 0005](0005-service-internal-architecture.md)).

## Decision

1. **HTTP & Structured Logging (Stdlib First):**
   - Use Go standard library **`net/http`** (Go 1.22+ method/path pattern routing) for REST handlers—zero web framework dependencies, smallest binary footprint, and native `http.Handler` compatibility for future OpenTelemetry middleware.
   - Use Go standard library **`log/slog`** configured for structured JSON output.
2. **PostgreSQL & Migrations:**
   - Use **`pgx/v5`** (pure Go, `CGO_ENABLED=0` friendly, native Postgres support).
   - Use **`sqlc`** to generate compile-time type-safe Go query code from plain `.sql` files inside `internal/adapter/postgres/`.
   - Use **`goose`** with `//go:embed` SQL migration files so migrations can execute directly from the single `scratch` binary (e.g., on startup or via a `migrate` subcommand) without external CLI containers.
3. **Two-Tier Testing Strategy (Incremental):**
   - **Unit tests (default `go test ./...`):** Test `domain/` and `app/` logic in milliseconds using small, hand-written in-memory fakes of the outbound ports (including an in-memory `UnitOfWork`). No containers or heavy mocking frameworks required.
   - **Integration tests (`//go:build integration`):** Test `adapter/postgres` (migrations, SQL queries, transactions) and `adapter/nats` (JetStream publish/consume) against our shared Podman Compose stack (`rivendell-forge-docs/infra/compose.yml`).
   - **Future upgrade (Testcontainers):** Keep **Testcontainers** (`testcontainers-go` / `testcontainers-rs` via the rootless Podman socket) on the roadmap for fully self-contained integration tests and CI once core slices are established.

## Consequences

- Minimal dependency tree keeps Go `scratch`/`distroless` images very small and easy to audit.
- `sqlc` + `buf` give strong compile-time guardrails over both SQL and Protobuf contracts—ideal feedback loops when writing or refactoring code with AI agents.
- Local testing stays fast (`go test ./...` runs in milliseconds) while real Postgres/NATS integration tests remain one command away (`go test -tags=integration ./...`).
