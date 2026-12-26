# Manual Testing Recipe with Bruno

Git-friendly, offline API collections for **The Forge of Rivendell** using [Bruno](https://www.usebruno.com/).

## 1. Boot the Full Stack

> [!TIP]
> **Start here.** `./up.sh` builds and boots **OpenBao**, **Postgres**, **NATS JetStream**, **`identity`** (`:8081`), **`smiths`** (`:8082`), **`materials`** (`:8083` HTTP / `:9093` gRPC), **`commissions`** (`:8084`), the web microfrontends, and the **Rust Edge Gateway & BFF** (`:8080`) together. Do **not** run individual services natively on the same ports alongside Compose.

```bash
cd rivendell-forge-docs/infra
./up.sh
```

*(Append `--logs` to tail container logs, or `--no-build` to reuse already-built images.)*

### Resetting to a Clean Slate

Collections like `identity-v1` and `smiths-v1` create and deactivate `celebrimbor@rivendell.elf`. Before re-running a collection from scratch (or switching between collections), reset all dev volumes (`OpenBao`, `Postgres`, `NATS`, `LGTM`, and tmpfs secrets) and boot fresh:

```bash
cd rivendell-forge-docs/infra
./up.sh --reset
```

To also start the **Grafana LGTM** observability stack (`http://localhost:3000` for Tempo traces, Loki logs, and Prometheus metrics) on a clean slate:

```bash
cd rivendell-forge-docs/infra
./up.sh --observability --reset
```

## 2. Open a Collection in Bruno (VS Code or Desktop)

**In VS Code:**
1. Install the **Bruno** VS Code extension.
2. Open the repository root (or `rivendell-forge-docs/`).
3. Open any `.bru` file under `rivendell-forge-docs/bruno/<collection>/`, select the **`local`** environment, and click **Send**.

**In the Bruno desktop app:**
1. Click **Open Collection** (not Import — these are native `.bru` files).
2. Select one of the five collection folders under `rivendell-forge-docs/bruno/`.
3. Select the **`local`** environment (`environments/local.bru`) in the top-right dropdown.

## 3. Available Collections

You can run requests top-to-bottom or right-click a collection and click **Run**; post-response scripts automatically pass tokens and IDs between steps, and Bruno's built-in cookie jar carries `HttpOnly` cookies across requests.

### 1. `bruno/gateway-v1` — Edge Gateway & Lean BFF (Rust `:8080`)
Verifies the Rust Edge Gateway (`http://localhost:8080`) directly:
1. **`01-gateway-healthz` & `02-gateway-readyz`** — Gateway `/healthz` and `/readyz` (`200 ok`).
2. **`03-bff-health`** — Aggregated `/bff/health` verifying all 4 backend services (`identity`, `smiths`, `materials`, `commissions`) are healthy.
3. **`04-protected-unauthenticated-401`** — Edge fail-fast `401` (`unauthorized`) on `GET /v1/smiths` with no credentials.
4. **`05-bff-login` & `06-bff-session`** — `POST /bff/auth/login` with `X-Forge-CSRF: 1` (`200`, sets `HttpOnly; SameSite=Lax` `forge_session` cookie) followed by `GET /bff/auth/session` (`200`, returns Elrond steward profile from the cookie).
5. **`07-csrf-rejected-403` vs `08-bff-logout` & `09-bff-session-after-logout`** — `POST /bff/auth/logout` without `X-Forge-CSRF` is rejected with `403` (`csrf_rejected`); repeating with `X-Forge-CSRF: 1` returns `204` and clears `forge_session` (`Max-Age=0`), after which `GET /bff/auth/session` returns `401`.

### 2. `bruno/identity-v1` — Identity Service (Go `:8081` / `:8080`)
Targets `http://localhost:8081` directly (or switch `baseUrl` in `environments/local.bru` to `http://localhost:8080` to exercise via the gateway):
1. **`1-system`** — `healthz`, `readyz`, and public Ed25519 JWKS (`/.well-known/jwks.json`).
2. **`2-auth`** — Login as Elrond (auto-saves tokens) and verify `/v1/auth/me`.
3. **`3-identities`** — Create Celebrimbor (`smith`), fetch by ID, promote to `master_smith`, deactivate, and list identities.
4. **`4-refresh-rotation`** — Rotate refresh token, replay the old token (`401` + revokes token family), confirm the newer token is rejected (`401`), and test idempotent logout (`204`).
5. **`5-nats`** — Inspect `http://localhost:8222/jsz?streams=true` for `FORGE_IDENTITY`.

### 3. `bruno/smiths-v1` — End-to-End `identity` → NATS → `smiths` (Rust `:8082` / `:8080`)
Targets `identity` (`:8081`) and `smiths` (`:8082`) directly (or point `identityBaseUrl` / `smithsBaseUrl` at `http://localhost:8080` to route through the gateway):
1. **`1-system`** — `healthz` and `readyz` on `http://localhost:8082`.
2. **`2-onboarding-flow`** — Login as Elrond (`identity`), create Celebrimbor (`smith`), verify auto-provisioning in `smiths` via NATS JetStream, enrich rank/specialties/bio via `PATCH`, and filter active `mithril_work` smiths.
3. **`3-smith-self-service`** — Login as Celebrimbor, fetch `/v1/smiths/me`, update own availability to `forging`, and confirm regular smiths receive `403` on `PATCH`.
4. **`4-deactivation-sync`** — Deactivate Celebrimbor in `identity`, confirm `smiths` marks the profile inactive/unavailable via NATS, and verify updates to inactive smiths fail with `409`.
5. **`5-nats`** — Inspect `http://localhost:8222/jsz?streams=true` to see both `FORGE_IDENTITY` and `FORGE_SMITHS`.

### 4. `bruno/materials-v1` — Materials Vault & Reservations (Swift `:8083` / `:8080`)
Routes through the Edge Gateway (`http://localhost:8080`, backed by `materials` on `:8083` HTTP / `:9093` gRPC):
1. **`01-steward-login`** — Authenticate as Elrond via `/v1/auth/login` and capture the Bearer token.
2. **`02-list-materials`** — List seeded vault materials and capture `materialId`.
3. **`03-restock-material`** — Record a `restock` adjustment on `materialId`.
4. **`04-list-movements`** — Inspect the immutable stock movement audit ledger.
5. **`05-list-reservations`** — Inspect active and historical material reservations.

### 5. `bruno/commissions-v1` — Commissions Lifecycle, Materials gRPC & Smiths Projection (Go `:8084` / `:8080`)
Routes through the Edge Gateway (`http://localhost:8080`, backed by `commissions` on `:8084`) and runs cleanly on a fresh `./up.sh --reset` stack:
1. **`01-steward-login` & `02-list-materials`** — Authenticate as Elrond and capture a seeded `materialId`.
2. **`03-onboard-smith` & `04-list-projected-smiths`** — Onboard `telchar@rivendell.elf` (`roles: ["smith"]`) via `POST /v1/identities` (handles `201` on a fresh stack or `409` on re-runs gracefully), pause briefly for the `identity → smiths → commissions` NATS projection, and capture `smithId` from `GET /v1/commissions/smiths?active=true`.
3. **`05-submit-commission` & `06-check-materials`** — Submit a royal blade commission and verify stock availability via `materials` gRPC (`:9093`).
4. **`07-approve-commission`, `08-start-commission` & `09-complete-commission`** — Approve and assign `smithId` (atomically reserving materials), start forging (consuming the reservation), and complete the commission.

## 4. Stop Everything

Stop containers while preserving dev volumes:

```bash
cd rivendell-forge-docs/infra
./down.sh
```

Or stop containers **and** wipe all dev volumes (`OpenBao`, `Postgres`, `NATS`, `LGTM`, and tmpfs secrets):

```bash
cd rivendell-forge-docs/infra
./down.sh --reset
```
