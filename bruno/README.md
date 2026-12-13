# Manual Testing Recipe with Bruno

Git-friendly, offline API collections for **The Forge of Rivendell** using [Bruno](https://www.usebruno.com/).

## 1. Open the Collection in Bruno (Desktop or VS Code)

**In VS Code (recommended if using VS Code):**
1. Install the **Bruno** VS Code extension.
2. Open the parent `rivendell-project/` folder (or `rivendell-forge-docs/`) in VS Code.
3. Open any `.bru` file under `bruno/identity-v1/`, select the **`local`** environment, and click **Send** directly inside your editor.

**In the Bruno desktop app:**
1. Launch **Bruno** and click **Open Collection** (not Import—these are native `.bru` files).
2. Select `rivendell-forge-docs/bruno/identity-v1`.
3. In the top-right environment dropdown, select **`local`** (`environments/local.bru`).

## 2. Start Local Infrastructure

```bash
cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
podman-compose up -d
```

*(To reset to a completely clean DB and NATS store, run `podman-compose down && podman volume rm rivendell-forge_postgres_data rivendell-forge_nats_data && podman-compose up -d`.)*

## 3. Run the Identity Service

In another terminal:

```bash
cd /home/serohe/repos/rivendell-project/rivendell-forge-identity

BOOTSTRAP_STEWARD_EMAIL=elrond@rivendell.elf \
BOOTSTRAP_STEWARD_NAME=Elrond \
BOOTSTRAP_STEWARD_PASSWORD=mithril-steward-secret \
go run ./cmd/identity
```

The service applies embedded `goose` migrations automatically, seeds `elrond@rivendell.elf` as the initial `steward`, and listens on `http://localhost:8081`.

## 4. Run Folders 1 → 5 in Bruno

You can click **Send** top-to-bottom—or right-click the collection and click **Run** to execute the entire sequence automatically! Post-response scripts save `accessToken`, `refreshToken`, `previousRefreshToken`, and `smithId` automatically:

1. **`1-system`** — `healthz`, `readyz` (Postgres + NATS), and public Ed25519 JWKS (`/.well-known/jwks.json`).
2. **`2-auth`** — Login as Elrond (auto-saves tokens) and verify `/v1/auth/me`.
3. **`3-identities`** — Create Celebrimbor (`smith`, auto-saves `smithId`), fetch by ID, promote to `master_smith`, and deactivate (emits `created`, `roles_updated`, and `deactivated` Protobuf events to NATS JetStream).
4. **`4-refresh-rotation`** — Rotate refresh token, replay the old token (`401` + revokes the entire token family), confirm the newer token is now also rejected (`401`), and test idempotent logout (`204`).
5. **`5-nats`** — Inspect `http://localhost:8222/jsz?streams=true` to see the `FORGE_IDENTITY` stream and its persisted message count.

## 5. Run the Smiths Service (Slice 2 — Rust) & Cross-Service Flow

To test the end-to-end **Go (`identity`) → NATS JetStream (Protobuf) → Rust (`smiths`)** flow, keep Postgres, NATS, and `identity` running, then start `smiths` in another terminal:

```bash
cd /home/serohe/repos/rivendell-project/rivendell-forge-smiths
cargo run
```

Open **`bruno/smiths-v1`** (select the **`local`** environment) and run folders `1` → `5`:

1. **`1-system`** — `healthz` and `readyz` on `http://localhost:8082`.
2. **`2-onboarding-flow`** — Login as Elrond (`identity`), create Celebrimbor (`smith`), verify auto-provisioning in `smiths`, enrich rank/specialties/bio via `PATCH`, and filter active `mithril_work` smiths.
3. **`3-smith-self-service`** — Login as Celebrimbor, fetch `/v1/smiths/me`, update own availability to `forging`, and confirm regular smiths receive `403` on `PATCH`.
4. **`4-deactivation-sync`** — Deactivate Celebrimbor in `identity`, confirm `smiths` marks the profile inactive/unavailable via NATS, and verify updates to inactive smiths fail with `409`.
5. **`5-nats`** — Inspect `http://localhost:8222/jsz?streams=true` to see both `FORGE_IDENTITY` and `FORGE_SMITHS`.

## 6. Stop Everything

1. Press `Ctrl+C` in the terminal running `go run ./cmd/identity`.
2. Stop Postgres and NATS:
   ```bash
   cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
   podman-compose down
   ```
