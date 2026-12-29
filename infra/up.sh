#!/usr/bin/env bash
set -euo pipefail

# Rebuilds service images and starts The Forge of Rivendell stack using
# environment-scoped Compose overlays (ADR 0017).
#
# Usage:
#   ./up.sh                       Start stack in default local mode (no OpenBao; deterministic DB creds + .local-secrets/)
#   ./up.sh --prod                Start stack in prod-parity mode (OpenBao + tmpfs /run/secrets; alias: --env prod)
#   ./up.sh --local               Explicitly select local mode (default; alias: --env local)
#   ./up.sh --deps-only           Start only backing infra (postgres + nats [+ otel-lgtm]; skips app builds)
#   ./up.sh --service <name>      Start only selected service(s) & their depends_on graph (repeatable; positional args also work)
#   ./up.sh --observability       Also start Grafana LGTM (--profile observability) and enable OTLP traces & logs
#   ./up.sh --no-cache            Force a clean cold rebuild (no layer cache) and start stack
#   ./up.sh --no-build            Skip image rebuild and start existing images
#   ./up.sh --reset               Wipe volumes (and .local-secrets/ in local mode) for the selected mode before starting fresh
#   ./up.sh --logs                Tail Compose logs after starting
#   ./up.sh -h|--help             Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_BASE="${SCRIPT_DIR}/compose.yml"
COMPOSE_LOCAL="${SCRIPT_DIR}/compose.local.yml"
COMPOSE_PROD="${SCRIPT_DIR}/compose.prod.yml"
LOCAL_SECRETS_DIR="${SCRIPT_DIR}/.local-secrets"

ENV_MODE="local"
BUILD=""
NO_CACHE=0
RESET=0
LOGS=0
OBSERVABILITY=0
DEPS_ONLY=0
SERVICES=()

usage() {
  sed -n '4,18p' "$0" | sed 's/^# \{0,1\}//'
}

validate_env_mode() {
  case "$1" in
    local|prod) ;;
    *)
      echo "[forge] Invalid --env value '$1'. Expected 'local' or 'prod'." >&2
      usage >&2
      exit 1
      ;;
  esac
}

resolve_workspace_dir() {
  if [[ -n "${FORGE_WORKSPACE_DIR:-}" ]]; then
    export FORGE_WORKSPACE_DIR
    return 0
  fi
  local candidate
  for candidate in "${SCRIPT_DIR}/../.." "${SCRIPT_DIR}/../../.."; do
    if [[ -d "${candidate}/rivendell-forge-identity" && -d "${candidate}/rivendell-forge-gateway" ]]; then
      FORGE_WORKSPACE_DIR="$(cd "${candidate}" && pwd)"
      export FORGE_WORKSPACE_DIR
      return 0
    fi
  done
}

ensure_local_secrets() {
  (
    umask 077
    mkdir -p "${LOCAL_SECRETS_DIR}"
    chmod 700 "${LOCAL_SECRETS_DIR}"

    local jwt_file="${LOCAL_SECRETS_DIR}/jwt_signing_private_key"
    local session_file="${LOCAL_SECRETS_DIR}/session_key"

    if [[ -d "${jwt_file}" ]]; then
      echo "[forge] Error: ${jwt_file} is a directory (remove it or run ./up.sh --reset)." >&2
      exit 1
    fi
    if [[ -d "${session_file}" ]]; then
      echo "[forge] Error: ${session_file} is a directory (remove it or run ./up.sh --reset)." >&2
      exit 1
    fi

    if [[ ! -s "${jwt_file}" ]]; then
      # RFC 8410 Ed25519 PKCS#8 PrivateKeyInfo DER = fixed 16-byte ASN.1 header + 32-byte seed.
      local b64
      b64="$((printf '\060\056\002\001\000\060\005\006\003\053\145\160\004\042\004\040'; head -c 32 /dev/urandom) | base64 | tr -d '\n')"
      printf '%s\n%s\n%s\n' '-----BEGIN PRIVATE KEY-----' "${b64}" '-----END PRIVATE KEY-----' > "${jwt_file}"
      chmod 0600 "${jwt_file}"
      echo "[forge] Generated local Ed25519 JWT signing key at infra/.local-secrets/jwt_signing_private_key"
    fi

    if [[ ! -s "${session_file}" ]]; then
      head -c 32 /dev/urandom | base64 | tr -d '\n' > "${session_file}"
      chmod 0600 "${session_file}"
      echo "[forge] Generated local AES-256-GCM session key at infra/.local-secrets/session_key"
    fi
  )
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --local)
      ENV_MODE="local"
      shift
      ;;
    --prod)
      ENV_MODE="prod"
      shift
      ;;
    --env)
      if [[ $# -lt 2 ]]; then
        echo "[forge] Missing value for --env (expected 'local' or 'prod')." >&2
        exit 1
      fi
      ENV_MODE="$2"
      shift 2
      ;;
    --env=*)
      ENV_MODE="${1#--env=}"
      shift
      ;;
    --deps-only)
      DEPS_ONLY=1
      shift
      ;;
    --service)
      if [[ $# -lt 2 ]]; then
        echo "[forge] Missing service name for --service." >&2
        exit 1
      fi
      SERVICES+=("$2")
      shift 2
      ;;
    --service=*)
      SERVICES+=("${1#--service=}")
      shift
      ;;
    -b|--build)
      BUILD=1
      shift
      ;;
    --no-build)
      BUILD=0
      shift
      ;;
    --no-cache)
      BUILD=1
      NO_CACHE=1
      shift
      ;;
    --observability)
      OBSERVABILITY=1
      shift
      ;;
    --reset)
      RESET=1
      shift
      ;;
    -f|--logs)
      LOGS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    -*)
      echo "[forge] Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
    *)
      SERVICES+=("$1")
      shift
      ;;
  esac
done

validate_env_mode "${ENV_MODE}"
resolve_workspace_dir

if [[ "${DEPS_ONLY}" == "1" && "${#SERVICES[@]}" -gt 0 ]]; then
  echo "[forge] Cannot combine --deps-only with explicit service names (${SERVICES[*]})." >&2
  exit 1
fi

if [[ -z "${BUILD}" ]]; then
  if [[ "${DEPS_ONLY}" == "1" ]]; then
    BUILD=0
  else
    BUILD=1
  fi
fi

if [[ "${ENV_MODE}" == "prod" ]]; then
  COMPOSE_OVERLAY="${COMPOSE_PROD}"
else
  COMPOSE_OVERLAY="${COMPOSE_LOCAL}"
fi

COMPOSE_FILES=(-f "${COMPOSE_BASE}" -f "${COMPOSE_OVERLAY}")

# Tear down any already-running stack containers across both modes (compose.yml +
# compose.prod.yml + observability is the full superset of all service names) to
# avoid rootless Podman/crun `exec.fifo` errors and port collisions when switching
# between `--env local` and `--env prod`. Named data volumes are preserved unless
# --reset is passed.
podman-compose --profile observability -f "${COMPOSE_BASE}" -f "${COMPOSE_PROD}" down >/dev/null 2>&1 || true

if [[ "${RESET}" == "1" ]]; then
  if [[ "${ENV_MODE}" == "local" ]]; then
    echo "[forge] Removing local Postgres, NATS volumes & infra/.local-secrets/..."
    podman volume rm -f \
      rivendell-forge_postgres_data_local \
      rivendell-forge_nats_data_local >/dev/null 2>&1 || true
    rm -rf "${LOCAL_SECRETS_DIR}"
  else
    echo "[forge] Removing prod OpenBao, Postgres, NATS & tmpfs secret volumes..."
    podman volume rm -f \
      rivendell-forge_openbao_data \
      rivendell-forge_postgres_data_prod \
      rivendell-forge_nats_data_prod \
      rivendell-forge_secrets_postgres \
      rivendell-forge_secrets_identity \
      rivendell-forge_secrets_smiths \
      rivendell-forge_secrets_materials \
      rivendell-forge_secrets_commissions \
      rivendell-forge_secrets_gateway >/dev/null 2>&1 || true
  fi
  if [[ "${OBSERVABILITY}" == "1" ]]; then
    echo "[forge] Removing Grafana LGTM volume..."
    podman volume rm -f rivendell-forge_lgtm_data >/dev/null 2>&1 || true
  fi
fi

if [[ "${ENV_MODE}" == "local" ]]; then
  ensure_local_secrets
fi

PROFILE_ARGS=()
if [[ "${OBSERVABILITY}" == "1" ]]; then
  PROFILE_ARGS=(--profile observability)
  export OTEL_EXPORTER_OTLP_ENDPOINT="${OTEL_EXPORTER_OTLP_ENDPOINT:-http://otel-lgtm:4318}"
else
  export OTEL_EXPORTER_OTLP_ENDPOINT=""
fi

TARGET_SERVICES=()
if [[ "${DEPS_ONLY}" == "1" ]]; then
  if [[ "${ENV_MODE}" == "prod" ]]; then
    TARGET_SERVICES=(openbao openbao-init postgres nats)
  else
    TARGET_SERVICES=(postgres nats)
  fi
  if [[ "${OBSERVABILITY}" == "1" ]]; then
    TARGET_SERVICES+=(otel-lgtm)
  fi
elif [[ "${#SERVICES[@]}" -gt 0 ]]; then
  TARGET_SERVICES=("${SERVICES[@]}")
fi

if [[ "${BUILD}" == "1" ]]; then
  BUILD_ARGS="--network=host"
  if [[ "${NO_CACHE}" == "1" ]]; then
    BUILD_ARGS="--network=host --no-cache"
    echo "[forge] Clean-rebuilding images (--env ${ENV_MODE}, --network=host --no-cache) and starting stack..."
  else
    echo "[forge] Building images (--env ${ENV_MODE}, --network=host) and starting stack..."
  fi
  podman-compose --podman-build-args="${BUILD_ARGS}" "${PROFILE_ARGS[@]}" "${COMPOSE_FILES[@]}" up -d --build "${TARGET_SERVICES[@]}"
else
  if [[ "${DEPS_ONLY}" == "1" ]]; then
    echo "[forge] Starting backing infrastructure (--env ${ENV_MODE}, --deps-only: ${TARGET_SERVICES[*]})..."
  else
    echo "[forge] Starting stack (--env ${ENV_MODE}, skipping build)..."
  fi
  podman-compose "${PROFILE_ARGS[@]}" "${COMPOSE_FILES[@]}" up -d "${TARGET_SERVICES[@]}"
fi

if [[ "${DEPS_ONLY}" == "1" ]]; then
  if [[ "${ENV_MODE}" == "prod" ]]; then
    echo "[forge] Backing infra is up (--env prod): Postgres :5432, NATS :4222/:8222, OpenBao http://localhost:8200 (token via ./bao-token.sh)"
  else
    echo "[forge] Backing infra is up (--env local): Postgres :5432 (forge_admin/forge_admin_dev), NATS :4222/:8222, keys in infra/.local-secrets/"
  fi
  if [[ "${OBSERVABILITY}" == "1" ]]; then
    echo "[forge] Grafana LGTM UI: http://localhost:3000 (OTLP HTTP: http://localhost:4318)"
  fi
elif [[ "${#TARGET_SERVICES[@]}" -gt 0 ]]; then
  echo "[forge] Selected services are up (--env ${ENV_MODE}): ${TARGET_SERVICES[*]}"
else
  if [[ "${ENV_MODE}" == "prod" ]]; then
    if [[ "${OBSERVABILITY}" == "1" ]]; then
      echo "[forge] Stack is up (--env prod) at http://localhost:8080 (OpenBao UI: http://localhost:8200 via ./bao-token.sh; Grafana LGTM UI: http://localhost:3000)"
    else
      echo "[forge] Stack is up (--env prod) at http://localhost:8080 (OpenBao UI: http://localhost:8200; token via ./bao-token.sh)"
    fi
  else
    if [[ "${OBSERVABILITY}" == "1" ]]; then
      echo "[forge] Stack is up (--env local, no OpenBao) at http://localhost:8080 (Grafana LGTM UI: http://localhost:3000)"
    else
      echo "[forge] Stack is up (--env local, no OpenBao) at http://localhost:8080"
    fi
  fi
fi

if [[ "${LOGS}" == "1" ]]; then
  exec podman-compose "${PROFILE_ARGS[@]}" "${COMPOSE_FILES[@]}" logs -f "${TARGET_SERVICES[@]}"
fi
