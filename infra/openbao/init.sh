#!/bin/sh
set -eu

# One-shot OpenBao bootstrap and secret renderer for The Forge of Rivendell
# (see docs/adr/0011-config-and-secrets-vault.md).
#
# Responsibilities:
#   1. Auto-initialize and unseal OpenBao on first boot (local dev bootstrap file
#      stored in the persistent openbao_data volume; never logged to stdout).
#   2. Enable KV v2 (secret/) and AppRole auth with least-privilege per-service policies.
#   3. Idempotently seed strong random DB passwords, a persistent Ed25519 PKCS#8 PEM
#      JWT signing key, bootstrap_steward_password, and gateway AES-256-GCM session_key.
#   4. Render per-service secret files into isolated RAM-backed tmpfs volumes via
#      one-shot `bao agent` (`exit_after_auth = true`) and exit cleanly.

umask 077

export BAO_ADDR="${BAO_ADDR:-http://openbao:8200}"
BOOTSTRAP_FILE="/openbao/file/.bootstrap"
WORK_DIR="/tmp/openbao-init-work"
SERVICES="postgres identity smiths materials commissions gateway"

cleanup() {
  rm -rf "$WORK_DIR" /tmp/openbao-agent
}
trap cleanup EXIT

mkdir -p "$WORK_DIR"

wait_for_openbao() {
  i=0
  while [ "$i" -lt 60 ]; do
    if wget -q -O /dev/null "${BAO_ADDR}/v1/sys/health?standbyok=true&sealedcode=200&uninitcode=200" 2>/dev/null; then
      return 0
    fi
    i=$((i + 1))
    sleep 0.5
  done
  echo "[openbao-init] Timed out waiting for OpenBao at ${BAO_ADDR}" >&2
  exit 1
}

random_password() {
  # 24 random bytes -> 32 URL-safe base64 characters (192 bits of entropy)
  head -c 24 /dev/urandom | base64 | tr '+/' '-_' | tr -d '=\n'
}

random_session_key() {
  # 32 random bytes -> standard base64 (256-bit AES-256-GCM key for BFF cookies)
  head -c 32 /dev/urandom | base64 | tr -d '\n'
}

generate_ed25519_pem() {
  # RFC 8410 Ed25519 PKCS#8 PrivateKeyInfo DER = fixed 16-byte ASN.1 header + 32-byte seed.
  b64=$( (printf '\060\056\002\001\000\060\005\006\003\053\145\160\004\042\004\040'; head -c 32 /dev/urandom) | base64 | tr -d '\n' )
  printf '%s\n%s\n%s\n' '-----BEGIN PRIVATE KEY-----' "$b64" '-----END PRIVATE KEY-----'
}

echo "[openbao-init] Waiting for OpenBao at ${BAO_ADDR}..."
wait_for_openbao

status_out=$(bao status 2>&1 || true)
initialized=$(printf '%s\n' "$status_out" | awk '/^Initialized[[:space:]]+/ {print $2}')
sealed=$(printf '%s\n' "$status_out" | awk '/^Sealed[[:space:]]+/ {print $2}')

if [ "$initialized" = "false" ]; then
  echo "[openbao-init] Initializing OpenBao for first local boot..."
  init_out=$(bao operator init -key-shares=1 -key-threshold=1)
  UNSEAL_KEY=$(printf '%s\n' "$init_out" | awk -F': ' '/^Unseal Key 1:/ {print $2}')
  ROOT_TOKEN=$(printf '%s\n' "$init_out" | awk -F': ' '/^Initial Root Token:/ {print $2}')

  if [ -z "$UNSEAL_KEY" ] || [ -z "$ROOT_TOKEN" ]; then
    echo "[openbao-init] Failed to parse initialization output." >&2
    exit 1
  fi

  printf 'UNSEAL_KEY=%s\nROOT_TOKEN=%s\n' "$UNSEAL_KEY" "$ROOT_TOKEN" > "$BOOTSTRAP_FILE"
  chmod 0600 "$BOOTSTRAP_FILE"
  sealed="true"
elif [ "$initialized" = "true" ]; then
  if [ ! -f "$BOOTSTRAP_FILE" ]; then
    echo "[openbao-init] OpenBao is initialized but ${BOOTSTRAP_FILE} is missing. Run ./up.sh --reset to reinitialize." >&2
    exit 1
  fi
  UNSEAL_KEY=$(awk -F= '/^UNSEAL_KEY=/ {print substr($0, index($0, "=") + 1)}' "$BOOTSTRAP_FILE")
  ROOT_TOKEN=$(awk -F= '/^ROOT_TOKEN=/ {print substr($0, index($0, "=") + 1)}' "$BOOTSTRAP_FILE")
else
  echo "[openbao-init] Unable to determine OpenBao status:" >&2
  printf '%s\n' "$status_out" >&2
  exit 1
fi

if [ "$sealed" = "true" ]; then
  echo "[openbao-init] Unsealing OpenBao..."
  bao operator unseal "$UNSEAL_KEY" >/dev/null
fi

export BAO_TOKEN="$ROOT_TOKEN"

# Enable KV v2 and AppRole auth idempotently
if ! bao secrets list | grep -q '^secret/'; then
  echo "[openbao-init] Enabling KV v2 secrets engine at secret/..."
  bao secrets enable -path=secret kv-v2 >/dev/null
fi

if ! bao auth list | grep -q '^approle/'; then
  echo "[openbao-init] Enabling AppRole auth method..."
  bao auth enable approle >/dev/null
fi

# Configure least-privilege HCL policies and per-service AppRoles
echo "[openbao-init] Syncing per-service policies and AppRoles..."
for svc in $SERVICES; do
  bao policy write "${svc}-policy" "/openbao-init/policies/${svc}.hcl" >/dev/null
  bao write "auth/approle/role/${svc}" \
    token_policies="${svc}-policy" \
    token_ttl=5m \
    token_max_ttl=10m \
    secret_id_ttl=5m \
    secret_id_num_uses=1 >/dev/null
done

# Seed secrets idempotently
if ! bao kv get secret/forge/postgres >/dev/null 2>&1; then
  echo "[openbao-init] Seeding strong random PostgreSQL credentials..."
  random_password > "$WORK_DIR/postgres_password"
  random_password > "$WORK_DIR/identity_db_password"
  random_password > "$WORK_DIR/smiths_db_password"
  random_password > "$WORK_DIR/materials_db_password"
  random_password > "$WORK_DIR/commissions_db_password"
  bao kv put secret/forge/postgres \
    "postgres_password=@${WORK_DIR}/postgres_password" \
    "identity_db_password=@${WORK_DIR}/identity_db_password" \
    "smiths_db_password=@${WORK_DIR}/smiths_db_password" \
    "materials_db_password=@${WORK_DIR}/materials_db_password" \
    "commissions_db_password=@${WORK_DIR}/commissions_db_password" >/dev/null
else
  bao kv get -field=identity_db_password secret/forge/postgres | tr -d '\r\n' > "$WORK_DIR/identity_db_password"
  bao kv get -field=smiths_db_password secret/forge/postgres | tr -d '\r\n' > "$WORK_DIR/smiths_db_password"
  bao kv get -field=materials_db_password secret/forge/postgres | tr -d '\r\n' > "$WORK_DIR/materials_db_password"
  if ! bao kv get -field=commissions_db_password secret/forge/postgres >/dev/null 2>&1; then
    echo "[openbao-init] Patching PostgreSQL secret with commissions_db_password..."
    random_password > "$WORK_DIR/commissions_db_password"
    bao kv patch secret/forge/postgres "commissions_db_password=@${WORK_DIR}/commissions_db_password" >/dev/null
  else
    bao kv get -field=commissions_db_password secret/forge/postgres | tr -d '\r\n' > "$WORK_DIR/commissions_db_password"
  fi
fi

if ! bao kv get secret/forge/identity >/dev/null 2>&1; then
  echo "[openbao-init] Seeding identity secrets (DB password, persistent Ed25519 JWT key, steward password)..."
  generate_ed25519_pem > "$WORK_DIR/jwt_signing_private_key"
  printf '%s' "${BOOTSTRAP_STEWARD_PASSWORD:-mithril-steward-secret}" > "$WORK_DIR/bootstrap_steward_password"
  bao kv put secret/forge/identity \
    "db_password=@${WORK_DIR}/identity_db_password" \
    "jwt_signing_private_key=@${WORK_DIR}/jwt_signing_private_key" \
    "bootstrap_steward_password=@${WORK_DIR}/bootstrap_steward_password" >/dev/null
fi

if ! bao kv get secret/forge/smiths >/dev/null 2>&1; then
  echo "[openbao-init] Seeding smiths secrets..."
  bao kv put secret/forge/smiths \
    "db_password=@${WORK_DIR}/smiths_db_password" >/dev/null
fi

if ! bao kv get secret/forge/materials >/dev/null 2>&1; then
  echo "[openbao-init] Seeding materials secrets..."
  bao kv put secret/forge/materials \
    "db_password=@${WORK_DIR}/materials_db_password" >/dev/null
fi

if ! bao kv get secret/forge/commissions >/dev/null 2>&1; then
  echo "[openbao-init] Seeding commissions secrets..."
  bao kv put secret/forge/commissions \
    "db_password=@${WORK_DIR}/commissions_db_password" >/dev/null
fi

if ! bao kv get secret/forge/gateway >/dev/null 2>&1; then
  echo "[openbao-init] Seeding gateway AES-256-GCM session key..."
  random_session_key > "$WORK_DIR/gateway_session_key"
  bao kv put secret/forge/gateway \
    "session_key=@${WORK_DIR}/gateway_session_key" >/dev/null
fi

# Render per-service secrets into isolated tmpfs volumes using one-shot OpenBao Agent
echo "[openbao-init] Rendering per-service secrets via one-shot OpenBao Agent..."
for svc in $SERVICES; do
  rm -f "/secrets/${svc}/"*
  mkdir -p "/tmp/openbao-agent/${svc}"
  bao read -field=role_id "auth/approle/role/${svc}/role-id" > "/tmp/openbao-agent/${svc}/role_id"
  bao write -f -field=secret_id "auth/approle/role/${svc}/secret-id" > "/tmp/openbao-agent/${svc}/secret_id"
  bao agent -config="/openbao-init/agent/${svc}.hcl"
  rm -rf "/tmp/openbao-agent/${svc}"
done

# Align permissions:
# - postgres:17-alpine runs 01-init-schemas.sh as UID 70 (postgres), while docker-entrypoint.sh
#   starts as UID 0; owning postgres secret files as 70:70 (0400) allows both UID 0 and UID 70.
# - identity, smiths, materials, commissions, and gateway run with userns_mode: keep-id:uid=65532,gid=65532, so files
#   owned by default rootless UID 0 (= host UID) appear owned by UID 65532 with mode 0400.
chown 70:70 \
  /secrets/postgres/postgres_password \
  /secrets/postgres/identity_db_password \
  /secrets/postgres/smiths_db_password \
  /secrets/postgres/materials_db_password \
  /secrets/postgres/commissions_db_password
chmod 0400 /secrets/postgres/* /secrets/identity/* /secrets/smiths/* /secrets/materials/* /secrets/commissions/* /secrets/gateway/*

unset BAO_TOKEN
echo "[openbao-init] Vault unsealed and per-service secrets rendered cleanly."
