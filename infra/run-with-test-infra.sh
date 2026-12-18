#!/usr/bin/env bash
set -euo pipefail

# Runs a service integration test command against the ephemeral RAM-backed
# Compose test stack (infra/compose.test.yml on 127.0.0.1:5433 & :4223).
#
# Environment flags:
#   KEEP_TEST_INFRA=1  Skip tearing down the test stack on exit (useful while debugging).
#   SKIP_TEST_INFRA=1  Do not start/stop the test stack; run the command directly against
#                      an already-running stack or caller-supplied DATABASE_URL / NATS_URL.

if [[ $# -eq 0 ]]; then
  echo "Usage: $0 <command> [args...]" >&2
  exit 2
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/compose.test.yml"
PG_USER="${POSTGRES_USER:-forge_admin}"
PG_DB="${POSTGRES_DB:-rivendell_forge}"

if [[ "${SKIP_TEST_INFRA:-0}" == "1" ]]; then
  exec "$@"
fi

cleanup() {
  local exit_code=$?
  if [[ "${KEEP_TEST_INFRA:-0}" != "1" ]]; then
    podman-compose -f "${COMPOSE_FILE}" down -v >/dev/null 2>&1 || true
  else
    echo "[test-infra] KEEP_TEST_INFRA=1 set; leaving rivendell-forge-test running on :5433 / :4223"
  fi
  return "${exit_code}"
}
trap cleanup EXIT

echo "[test-infra] Starting ephemeral Postgres (:5433) + NATS JetStream (:4223)..."
podman-compose -f "${COMPOSE_FILE}" up -d

echo "[test-infra] Waiting for postgres-test TCP readiness..."
pg_ready=0
for _ in $(seq 1 30); do
  if podman-compose -f "${COMPOSE_FILE}" exec -T postgres-test \
    pg_isready -h 127.0.0.1 -p 5432 -U "${PG_USER}" -d "${PG_DB}" >/dev/null 2>&1; then
    pg_ready=1
    break
  fi
  sleep 0.5
done

if [[ "${pg_ready}" != "1" ]]; then
  echo "[test-infra] ERROR: postgres-test did not become ready in time" >&2
  podman-compose -f "${COMPOSE_FILE}" logs postgres-test >&2 || true
  exit 1
fi

echo "[test-infra] Waiting for nats-test readiness..."
nats_ready=0
for _ in $(seq 1 30); do
  if curl -sf http://127.0.0.1:8223/healthz >/dev/null 2>&1; then
    nats_ready=1
    break
  fi
  sleep 0.25
done

if [[ "${nats_ready}" != "1" ]]; then
  echo "[test-infra] ERROR: nats-test did not become ready in time" >&2
  podman-compose -f "${COMPOSE_FILE}" logs nats-test >&2 || true
  exit 1
fi

echo "[test-infra] Ready. Running: $*"
"$@"
