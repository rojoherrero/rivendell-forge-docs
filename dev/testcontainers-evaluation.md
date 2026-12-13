# Testcontainers Evaluation (Slice 2.5)

> **Date:** 2026-12-13  
> **Decision:** **Defer Testcontainers** — keep our fast two-tier strategy (in-memory unit fakes + Podman Compose integration tests) for local development and future CI (`services:` containers).

## 1. Host Environment Check

| Check | Result |
| --- | --- |
| Container runtime | Rootless Podman `6.2.1` + `podman-compose 1.6.0` (Linux + SELinux) |
| `systemctl --user is-enabled podman.socket` | `disabled` (`/run/user/$UID/podman/podman.sock` not active) |
| Current integration test runtime (Compose) | **~1.2s** (`rivendell-forge-identity`, Go) · **~0.23s** (`rivendell-forge-smiths`, Rust) |

## 2. Trade-off Analysis: Compose vs. Testcontainers

| Dimension | Shared Podman Compose *(Current)* | Testcontainers (`testcontainers-go` / `testcontainers-rs`) |
| --- | --- | --- |
| **Rootless Podman + SELinux friction** | Zero extra daemons; works out of the box with `podman-compose up -d`. | Requires enabling `podman.socket`, setting `DOCKER_HOST=unix://$XDG_RUNTIME_DIR/podman/podman.sock`, and typically `TESTCONTAINERS_RYUK_DISABLED=true` to avoid Ryuk socket-mount permission errors under SELinux. |
| **Test feedback loop** | Sub-second (`0.23s`–`1.2s`) against already-warm Postgres + NATS. | ~3–8s per run (container create + Postgres startup/init + NATS startup + teardown). |
| **Dependency & build footprint** | Zero test-harness dependencies in `go.mod` or `Cargo.toml`. | Pulls Docker client SDKs (`moby`/`docker` in Go; `bollard` in Rust) into dependency trees and slows clean compiles. |
| **Polyglot parity (Go, Rust, Swift)** | Single `infra/compose.yml` works identically across Go, Rust, and future Swift (`materials`). | Swift has no mature first-class Testcontainers ecosystem comparable to Go/Rust, creating an asymmetric testing story. |
| **Schema isolation verification** | Shared `infra/postgres/init/01-init-schemas.sh` creates `identity_user` / `smiths_user` automatically so cross-schema denial tests run verbatim. | Each service repo must duplicate or mount the Postgres schema/role init script. |
| **CI portability (GitHub Actions)** | Works natively with GitHub Actions `services:` (`postgres:17-alpine`, `nats:2-scratch`) or `podman-compose`, no nested Docker-in-Docker tricks. | Self-contained per `go test` / `cargo test` command on Docker-enabled runners. |

## 3. Recommendation

1. **Keep the current Compose-backed integration tests** (`//go:build integration` in Go, `#[ignore]` in Rust) as the standard across all polyglot services (Go, Rust, and planned Swift).
2. **Preserve clean test isolation** by keeping unique per-test consumer names and deterministic cleanup (`TRUNCATE` / row deletion) in every integration test.
3. **Revisit Testcontainers only if** a future service requires ephemeral multi-node or fault-injected containers (e.g., killing a broker mid-test) that cannot be expressed cleanly against the shared Compose stack.

### Future Opt-In Playbook (Rootless Podman)

If we ever enable Testcontainers on this host:

```bash
systemctl --user enable --now podman.socket
export DOCKER_HOST="unix://${XDG_RUNTIME_DIR}/podman/podman.sock"
export TESTCONTAINERS_RYUK_DISABLED=true
```
