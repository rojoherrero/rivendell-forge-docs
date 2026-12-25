#!/usr/bin/env bash
set -euo pipefail

# Stops and removes The Forge of Rivendell local Compose stack (infra/compose.yml).
#
# Usage:
#   ./down.sh            Stop and remove containers & network (preserves OpenBao/DB/NATS/LGTM volumes)
#   ./down.sh --reset    Stop, remove containers & network, AND wipe dev OpenBao/Postgres/NATS/LGTM volumes
#   ./down.sh -h|--help  Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/compose.yml"

RESET=0
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --reset)
      RESET=1
      shift
      ;;
    -h|--help)
      sed -n '3,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      EXTRA_ARGS+=("$1")
      shift
      ;;
  esac
done

echo "[forge] Shutting down Compose stack..."
podman-compose --profile observability -f "${COMPOSE_FILE}" down "${EXTRA_ARGS[@]}" | awk '
  /^rivendell-forge_rivendell_forge$/ {
    print "[forge] Removed network: " $0
    next
  }
  /^[0-9a-f]{64}$/ {
    print "[forge] Removed pod: " substr($0, 1, 12)
    next
  }
  /^rivendell-forge_/ {
    count[$0]++
    if (count[$0] == 1) {
      if (!seen_stop) { print "[forge] Stopped containers:"; seen_stop = 1 }
      print "  - " $0
    } else {
      if (!seen_rm) { print "[forge] Removed containers:"; seen_rm = 1 }
      print "  - " $0
    }
    next
  }
  { print }
'

if [[ "${RESET}" == "1" ]]; then
  echo "[forge] Removing dev OpenBao, Postgres, NATS, LGTM & tmpfs secret volumes..."
  podman volume rm -f \
    rivendell-forge_openbao_data \
    rivendell-forge_postgres_data \
    rivendell-forge_nats_data \
    rivendell-forge_lgtm_data \
    rivendell-forge_secrets_postgres \
    rivendell-forge_secrets_identity \
    rivendell-forge_secrets_smiths \
    rivendell-forge_secrets_materials \
    rivendell-forge_secrets_commissions \
    rivendell-forge_secrets_gateway >/dev/null 2>&1 || true
fi

echo "[forge] Stack stopped."
