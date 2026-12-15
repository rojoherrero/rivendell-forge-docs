# Slice 4.5 Proposal — Ephemeral Independent Test Stack (`infra/compose.test.yml`)

> **Date:** 2026-12-15  
> **Status:** Scheduled as **Slice 4.5** (after Slice 4.4 `smiths`, before Slice 5 `commissions`)  
> **Related:** [slice-4-refactoring-plan.md](slice-4-refactoring-plan.md), [testcontainers-evaluation.md](testcontainers-evaluation.md), [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md)

## Problem

Currently, integration tests in `rivendell-forge-identity`, `rivendell-forge-smiths`, and `rivendell-forge-materials` target the main development Compose stack (`infra/compose.yml`: Postgres on `:5432` with persistent `postgres_data`, NATS on `:4222` with persistent `nats_data`):
1. Integration test cleanup (`TRUNCATE ... CASCADE`) wipes live/seeded development data in the shared dev database.
2. Running `make test-integration` fails whenever the main dev Compose stack is stopped.

## Proposed Solution

Add a lightweight, self-contained **`infra/compose.test.yml`** (distinct Compose project name `rivendell-forge-test`) spinning up **RAM-backed (`tmpfs`), volume-free** containers on non-conflicting ports:
- **`postgres-test`** (`postgres:17-alpine`) on **`127.0.0.1:5433`** using `tmpfs: /var/lib/postgresql/data` and mounting the same `./postgres/init:/docker-entrypoint-initdb.d:ro,Z` so schema/role isolation tests run verbatim.
- **`nats-test`** (`nats:2-scratch`, `-js -sd /tmp/nats`) on **`127.0.0.1:4223`** with `tmpfs: /tmp/nats`.

Wire each service's `make test-integration` target (`materials`, `identity`, `smiths`) to:
1. Start `compose.test.yml` (waiting for `postgres-test` healthcheck),
2. Run the integration test suite with `DATABASE_URL=...localhost:5433/...` and `NATS_URL=nats://localhost:4223`,
3. Always tear down (`podman-compose -f .../compose.test.yml down -v`) via a shell `trap ... EXIT`.

## Benefits
- **Zero risk to dev/prod data:** Never touches `:5432` / `:4222` or persistent volumes.
- **Polyglot parity:** Works identically for Go, Rust, and Swift with zero language SDK dependencies or `podman.socket`/SELinux Ryuk friction.
- **Fast startup:** `tmpfs`-backed Postgres + NATS boots and tears down in ~2–3 seconds.
