# Manual Testing Recipe with Bruno

Git-friendly, offline API collections for **The Forge of Rivendell** using [Bruno](https://www.usebruno.com/).

## 1. Open the Collection in Bruno

1. Launch **Bruno**.
2. Click **Open Collection** (not Import—these are native `.bru` files!).
3. Select `/home/serohe/repos/rivendell-project/rivendell-forge-docs/bruno/identity-v1`.
4. In the top-right environment dropdown, select **`local`** (`environments/local.bru`).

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

## 5. Stop Everything

1. Press `Ctrl+C` in the terminal running `go run ./cmd/identity`.
2. Stop Postgres and NATS:
   ```bash
   cd /home/serohe/repos/rivendell-project/rivendell-forge-docs/infra
   podman-compose down
   ```
