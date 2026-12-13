# AI Engineering Retrospectives

Short post-slice reflections on what worked well when building **The Forge of Rivendell** with AI, where friction showed up, and what to refine next slice.

---

## Slice 0 & Slice 1 — Architecture Foundations + `rivendell-forge-identity` (Go)

**Date:** 2026-12-13

### What Worked Really Well
- **Interview before coding (`/grill-me` → ADRs):** Walking through decisions one branch at a time uncovered major requirements *before* writing code (starting with workforce management, dedicated Identity/AuthN service, slim `distroless`/`scratch` containers, Pragmatic Hexagonal + `UnitOfWork`, and Go `net/http` + `sqlc` + `goose`).
- **Spec + Contracts first (`specs/001`, OpenAPI, Protobuf):** Having concrete specs and contracts in `rivendell-forge-docs` meant Slice 1 compiled and passed all unit tests, real Postgres + NATS integration tests, and the 18.1 MB container build on the first run.
- **Compile-time guardrails (`buf` + `sqlc` + Go `-race`):** Running `buf lint`/`buf generate` and `sqlc generate` via Podman containers gave instant machine-verifiable feedback without polluting the host machine.
- **Native Bruno collection:** Replacing `curl` snippets with plain-text `.bru` files + post-response variable scripts made manual verification effortless and Git-diffable.

### Friction & Lessons Learned
- **Rootless Podman + `systemd-resolved` DNS:** Containers needing outbound network (`github-mcp-server`, `buf generate` remote plugins, `podman build`) needed `--network=host` on this host. Captured in `Makefile` and `compose.yml` so Slice 2 inherits it cleanly.
- **Integration test data hygiene:** Running integration tests against the shared dev Postgres left a seeded test steward behind, causing a confusing `401` on manual Bruno testing. Added `t.Cleanup` truncation so integration tests always leave the DB clean.
- **GitHub SHA-256 repos:** Creating repos on GitHub with SHA-256 requires initializing local repos with `git init --object-format=sha256` (or cloning after creation).
- **Podman OCI `HEALTHCHECK` warning:** OCI builds ignore `HEALTHCHECK` inside `Containerfile`; keep healthchecks in `compose.yml` using the binary's `--healthcheck` flag.

### Adjustments for Slice 2 (`rivendell-forge-smiths` in Rust)
- Start Slice 2 in a **fresh conversation** inside `rivendell-forge-smiths` (pointing it at `rivendell-forge-docs/AGENTS.md`, ADRs, and a new `specs/002-smiths-service.md`) to test how self-contained our documentation really is.
- Remember ADR 0005's Rust `UnitOfWork` idiom (`begin_tx() -> TxScope` with `.commit().await` / drop-to-rollback) to avoid async closure lifetime friction.
- Add `t.Cleanup` / per-test DB cleanup from the start in Rust integration tests, and add a `bruno/smiths-v1` collection alongside `openapi/smiths-v1.yaml`.
