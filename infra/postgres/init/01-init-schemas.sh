#!/bin/sh
set -eu

# Creates per-microservice schemas and least-privilege roles inside the single
# local Postgres instance (see docs/adr/0004-local-infra-and-messaging-reliability.md
# and docs/adr/0011-config-and-secrets-vault.md).
#
# Supports standard *_FILE secret mounts (used with OpenBao in compose.yml) with
# automatic fallback to direct environment variables (used by compose.test.yml).

read_secret() {
  var_name="$1"
  file_var="${var_name}_FILE"

  eval "file_path=\${${file_var}:-}"
  eval "direct_val=\${${var_name}:-}"

  if [ -n "$file_path" ]; then
    if [ ! -r "$file_path" ]; then
      echo "[postgres-init] Secret file for ${var_name} is not readable: ${file_path}" >&2
      exit 1
    fi
    tr -d '\r\n' < "$file_path"
  elif [ -n "$direct_val" ]; then
    printf '%s' "$direct_val"
  else
    echo "[postgres-init] Missing required secret: set ${file_var} or ${var_name}" >&2
    exit 1
  fi
}

IDENTITY_DB_PASSWORD="$(read_secret IDENTITY_DB_PASSWORD)"
SMITHS_DB_PASSWORD="$(read_secret SMITHS_DB_PASSWORD)"
MATERIALS_DB_PASSWORD="$(read_secret MATERIALS_DB_PASSWORD)"
COMMISSIONS_DB_PASSWORD="$(read_secret COMMISSIONS_DB_PASSWORD)"

psql -v ON_ERROR_STOP=1 \
  --username "$POSTGRES_USER" \
  --dbname "$POSTGRES_DB" \
  -v identity_user="$IDENTITY_DB_USER" \
  -v identity_pw="$IDENTITY_DB_PASSWORD" \
  -v smiths_user="$SMITHS_DB_USER" \
  -v smiths_pw="$SMITHS_DB_PASSWORD" \
  -v materials_user="$MATERIALS_DB_USER" \
  -v materials_pw="$MATERIALS_DB_PASSWORD" \
  -v commissions_user="$COMMISSIONS_DB_USER" \
  -v commissions_pw="$COMMISSIONS_DB_PASSWORD" <<-'EOSQL'
  -- Prevent services from accidentally creating objects in the shared public schema.
  REVOKE CREATE ON SCHEMA public FROM PUBLIC;

  -- Identity service (Go — Slice 1)
  CREATE ROLE :"identity_user" LOGIN PASSWORD :'identity_pw';
  CREATE SCHEMA identity AUTHORIZATION :"identity_user";
  REVOKE ALL ON SCHEMA identity FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA identity TO :"identity_user";
  ALTER ROLE :"identity_user" SET search_path = identity;

  -- Smiths service (Rust — Slice 2)
  CREATE ROLE :"smiths_user" LOGIN PASSWORD :'smiths_pw';
  CREATE SCHEMA smiths AUTHORIZATION :"smiths_user";
  REVOKE ALL ON SCHEMA smiths FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA smiths TO :"smiths_user";
  ALTER ROLE :"smiths_user" SET search_path = smiths;

  -- Materials service (Swift — Slice 3 Part 2)
  CREATE ROLE :"materials_user" LOGIN PASSWORD :'materials_pw';
  CREATE SCHEMA materials AUTHORIZATION :"materials_user";
  REVOKE ALL ON SCHEMA materials FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA materials TO :"materials_user";
  ALTER ROLE :"materials_user" SET search_path = materials;

  -- Commissions service (Go — Slice 8)
  CREATE ROLE :"commissions_user" LOGIN PASSWORD :'commissions_pw';
  CREATE SCHEMA commissions AUTHORIZATION :"commissions_user";
  REVOKE ALL ON SCHEMA commissions FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA commissions TO :"commissions_user";
  ALTER ROLE :"commissions_user" SET search_path = commissions;
EOSQL
