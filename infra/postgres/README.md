# Connecting to Local PostgreSQL (DBeaver, psql, etc.)

PostgreSQL credentials depend on which boot mode you started (see [ADR 0017](../../adr/0017-environment-scoped-boot-modes.md) and [ADR 0011](../../adr/0011-config-and-secrets-vault.md)):

- **Local mode (default `./up.sh` or `./up.sh --deps-only`):** deterministic dev passwords (overridable in `infra/.env`), stored in volume `rivendell-forge_postgres_data_local`.
- **Prod mode (`./up.sh --prod`):** randomly generated passwords stored in **OpenBao** (`secret/forge/postgres`), stored in volume `rivendell-forge_postgres_data_prod`.

## Connection Settings

| Field | Value |
| --- | --- |
| **Host** | `localhost` |
| **Port** | `5432` |
| **Database** | `rivendell_forge` |
| **SSL Mode** | `disable` *(local dev)* |

## Mode 1 — Default Local Mode (`./up.sh` / `--local`)

| SQL User | Default Schema | Default Password (`infra/.env` override) |
| --- | --- | --- |
| `forge_admin` | *(all schemas)* | `forge_admin_dev` (`POSTGRES_PASSWORD`) |
| `identity_user` | `identity` | `identity_dev_pass` (`IDENTITY_DB_PASSWORD`) |
| `smiths_user` | `smiths` | `smiths_dev_pass` (`SMITHS_DB_PASSWORD`) |
| `materials_user` | `materials` | `materials_dev_pass` (`MATERIALS_DB_PASSWORD`) |
| `commissions_user` | `commissions` | `commissions_dev_pass` (`COMMISSIONS_DB_PASSWORD`) |

Quick `psql` one-liner:

```bash
PGPASSWORD=forge_admin_dev psql -h localhost -p 5432 -U forge_admin -d rivendell_forge
```

## Mode 2 — OpenBao Vault Mode (`./up.sh --prod`)

### Option A — Quick CLI Lookup

From `rivendell-forge-docs/infra/`:

```bash
# Admin password (forge_admin — sees all schemas: identity, smiths, materials, commissions)
podman exec -e BAO_ADDR=http://127.0.0.1:8200 -e BAO_TOKEN="$(./bao-token.sh)" \
  rivendell-forge_openbao_1 bao kv get -field=postgres_password secret/forge/postgres
```

For a single service-scoped user, replace `postgres_password` with the matching key:

| SQL User | Default Schema | OpenBao Field (`secret/forge/postgres`) |
| --- | --- | --- |
| `forge_admin` | *(all schemas)* | `postgres_password` |
| `identity_user` | `identity` | `identity_db_password` |
| `smiths_user` | `smiths` | `smiths_db_password` |
| `materials_user` | `materials` | `materials_db_password` |
| `commissions_user` | `commissions` | `commissions_db_password` |

### Option B — OpenBao Web UI

1. Print your OpenBao root token from `rivendell-forge-docs/infra/`:
   ```bash
   ./bao-token.sh
   ```
2. Open `http://localhost:8200`, select **Token**, and sign in.
3. Navigate to **Secrets** → **`secret/`** → **`forge/postgres`** and copy `postgres_password` (or a service-specific `*_db_password`).

### Quick `psql` One-Liner (`--prod`)

```bash
cd rivendell-forge-docs/infra
PGPASSWORD="$(podman exec -e BAO_ADDR=http://127.0.0.1:8200 -e BAO_TOKEN="$(./bao-token.sh)" \
  rivendell-forge_openbao_1 bao kv get -field=postgres_password secret/forge/postgres)" \
  psql -h localhost -p 5432 -U forge_admin -d rivendell_forge
```

## Password Lifecycle

- Local-mode passwords stay constant unless overridden before first boot (or after `./up.sh --reset`).
- Prod-mode generated passwords are persisted inside `rivendell-forge_openbao_data` and **stay the same across normal `./down.sh` / `./up.sh --prod` restarts** (regenerated only on `./up.sh --prod --reset` or `./down.sh --reset --prod`).
- Switching between `./up.sh` (local) and `./up.sh --prod` uses separate Postgres volumes (`*_local` vs `*_prod`), so DBeaver connections for each mode never break each other.
