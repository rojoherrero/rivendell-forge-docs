# Manual Testing Recipe with Bruno

Git-friendly, offline API collections for **The Forge of Rivendell** using [Bruno](https://www.usebruno.com/).

## 1. Boot the Full Stack with Podman Compose (Recommended)

> [!TIP]
> **Start here.** One command builds and boots **Postgres**, **NATS JetStream**, **`identity`** (`:8081`), and **`smiths`** (`:8082`) together — do **not** run `go run` or `cargo run` alongside Compose or ports `8081`/`8082` will collide.

```bash
cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
podman-compose up -d --build
podman-compose ps
```

*(Watch startup migrations, steward bootstrap, and NATS sync logs with `podman-compose logs -f identity smiths`.)*

### Resetting to a Clean Slate

Both collections create `celebrimbor@rivendell.elf`. Before re-running a collection from scratch (or switching between collections), wipe the Postgres and NATS volumes so you don't hit a `409 Conflict`:

```bash
cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
podman-compose down
podman volume rm rivendell-forge_postgres_data rivendell-forge_nats_data 2>/dev/null || true
podman-compose up -d --build
```

<details>
<summary><strong>Optional (Active Dev Only):</strong> Run a service natively with <code>go run</code> / <code>cargo run</code></summary>

If you are editing one service and want fast local rebuilds, start only the other services in Compose so that service's port stays free:

```bash
# Example: run backing infra only
cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
podman-compose up -d postgres nats

# Terminal 2 — Identity (Go :8081)
cd /home/serohe/repos/rivendell-project/rivendell-forge-identity
BOOTSTRAP_STEWARD_EMAIL=elrond@rivendell.elf \
BOOTSTRAP_STEWARD_NAME=Elrond \
BOOTSTRAP_STEWARD_PASSWORD=mithril-steward-secret \
go run ./cmd/identity

# Terminal 3 — Smiths (Rust :8082)
cd /home/serohe/repos/rivendell-project/rivendell-forge-smiths
cargo run
```

</details>

## 2. Open the Collection in Bruno (VS Code or Desktop)

**In VS Code:**
1. Install the **Bruno** VS Code extension.
2. Open `/home/serohe/repos/rivendell-forge.code-workspace` (or `rivendell-forge-docs/`).
3. Open any `.bru` file under `bruno/identity-v1/` or `bruno/smiths-v1/`, select the **`local`** environment, and click **Send**.

**In the Bruno desktop app:**
1. Click **Open Collection** (not Import — these are native `.bru` files).
2. Select `rivendell-forge-docs/bruno/identity-v1` or `rivendell-forge-docs/bruno/smiths-v1`.
3. Select the **`local`** environment (`environments/local.bru`) in the top-right dropdown.

## 3. Available Collections

You can run requests top-to-bottom or right-click a collection and click **Run**; post-response scripts automatically save tokens and IDs between steps.

### `bruno/identity-v1` — Identity Service (Slice 1, Go `:8081`)
1. **`1-system`** — `healthz`, `readyz`, and public Ed25519 JWKS (`/.well-known/jwks.json`).
2. **`2-auth`** — Login as Elrond (auto-saves tokens) and verify `/v1/auth/me`.
3. **`3-identities`** — Create Celebrimbor (`smith`), fetch by ID, promote to `master_smith`, and deactivate.
4. **`4-refresh-rotation`** — Rotate refresh token, replay the old token (`401` + revokes token family), confirm newer token is rejected (`401`), and test idempotent logout (`204`).
5. **`5-nats`** — Inspect `http://localhost:8222/jsz?streams=true` for `FORGE_IDENTITY`.

### `bruno/smiths-v1` — End-to-End `identity` → NATS → `smiths` (Slice 2, Rust `:8082`)
1. **`1-system`** — `healthz` and `readyz` on `http://localhost:8082`.
2. **`2-onboarding-flow`** — Login as Elrond (`identity`), create Celebrimbor (`smith`), verify auto-provisioning in `smiths` via NATS JetStream, enrich rank/specialties/bio via `PATCH`, and filter active `mithril_work` smiths.
3. **`3-smith-self-service`** — Login as Celebrimbor, fetch `/v1/smiths/me`, update own availability to `forging`, and confirm regular smiths receive `403` on `PATCH`.
4. **`4-deactivation-sync`** — Deactivate Celebrimbor in `identity`, confirm `smiths` marks the profile inactive/unavailable via NATS, and verify updates to inactive smiths fail with `409`.
5. **`5-nats`** — Inspect `http://localhost:8222/jsz?streams=true` to see both `FORGE_IDENTITY` and `FORGE_SMITHS`.

## 4. Stop Everything

```bash
cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
podman-compose down
```
*(If you started any service natively with `go run`/`cargo run`, press `Ctrl+C` in its terminal too.)*
