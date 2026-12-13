#!/bin/sh
set -eu

# Creates per-microservice schemas and least-privilege roles inside the single
# local Postgres instance (see docs/adr/0004-local-infra-and-messaging-reliability.md).

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
  -- Prevent services from accidentally creating objects in the shared public schema.
  REVOKE CREATE ON SCHEMA public FROM PUBLIC;

  -- Identity service (Go — Slice 1)
  CREATE ROLE ${IDENTITY_DB_USER} LOGIN PASSWORD '${IDENTITY_DB_PASSWORD}';
  CREATE SCHEMA identity AUTHORIZATION ${IDENTITY_DB_USER};
  REVOKE ALL ON SCHEMA identity FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA identity TO ${IDENTITY_DB_USER};
  ALTER ROLE ${IDENTITY_DB_USER} SET search_path = identity;

  -- Smiths service (Rust — Slice 2)
  CREATE ROLE ${SMITHS_DB_USER} LOGIN PASSWORD '${SMITHS_DB_PASSWORD}';
  CREATE SCHEMA smiths AUTHORIZATION ${SMITHS_DB_USER};
  REVOKE ALL ON SCHEMA smiths FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA smiths TO ${SMITHS_DB_USER};
  ALTER ROLE ${SMITHS_DB_USER} SET search_path = smiths;

  -- Materials service (Swift — Slice 3 Part 2)
  CREATE ROLE ${MATERIALS_DB_USER} LOGIN PASSWORD '${MATERIALS_DB_PASSWORD}';
  CREATE SCHEMA materials AUTHORIZATION ${MATERIALS_DB_USER};
  REVOKE ALL ON SCHEMA materials FROM PUBLIC;
  GRANT USAGE, CREATE ON SCHEMA materials TO ${MATERIALS_DB_USER};
  ALTER ROLE ${MATERIALS_DB_USER} SET search_path = materials;
EOSQL
