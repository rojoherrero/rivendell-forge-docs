# Connecting to Local PostgreSQL (DBeaver, psql, etc.)

In the local Compose stack (`infra/compose.yml`), PostgreSQL passwords are auto-generated and stored in **OpenBao** (`secret/forge/postgres`) rather than hardcoded in source or Compose files (see [ADR 0011](../../docs/adr/0011-config-and-secrets-vault.md)).

## Connection Settings

| Field | Value |
| --- | --- |
| **Host** | `localhost` |
| **Port** | `5432` |
| **Database** | `rivendell_forge` |
| **Username** | `forge_admin` *(admin across all schemas)* — or `identity_user`, `smiths_user`, `materials_user`, `commissions_user` |
| **Password** | Retrieved from OpenBao (below) |
| **SSL Mode** | `disable` *(local dev)* |

## Retrieving the Password

### Option 1 — Quick CLI Lookup (fastest)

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

### Option 2 — OpenBao Web UI

1. Print your local dev root token from `rivendell-forge-docs/infra/`:
   ```bash
   ./bao-token.sh
   ```
2. Open `http://localhost:8200`, select **Token**, and sign in.
3. Navigate to **Secrets** → **`secret/`** → **`forge/postgres`** and copy `postgres_password` (or a service-specific `*_db_password`).

### Quick `psql` One-Liner (via Container)

```bash
cd rivendell-forge-docs/infra
PGPASSWORD="$(podman exec -e BAO_ADDR=http://127.0.0.1:8200 -e BAO_TOKEN="$(./bao-token.sh)" \
  rivendell-forge_openbao_1 bao kv get -field=postgres_password secret/forge/postgres)" \
  psql -h localhost -p 5432 -U forge_admin -d rivendell_forge
```

## Password Lifecycle

- Generated passwords are persisted inside the `rivendell-forge_openbao_data` volume and **stay the same across normal `./down.sh` / `./up.sh` restarts**.
- You only need to refresh your saved password in DBeaver if you wipe volumes with `./up.sh --reset` or `./down.sh --reset`.
