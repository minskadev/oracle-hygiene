#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-${ROOT_DIR}/.env}"
HANDOFF_FILE="${HANDOFF_FILE:-${ROOT_DIR}/deployments/sepolia-handoff.env}"
TARGETS_FILE="${TARGETS_FILE:-${ROOT_DIR}/deployments/sepolia-demo-targets.env}"
CONFIG_FILE="${CONFIG_FILE:-${ROOT_DIR}/cre/oracle-hygiene-scan/config.production.json}"
CRE_ENV_FILE="${CRE_ENV_FILE:-${ROOT_DIR}/cre/.env}"
CRE_LOG_FILE="${CRE_LOG_FILE:-/tmp/oracle-hygiene-sepolia-demo.log}"
DASHBOARD_DIR="${ROOT_DIR}/apps/dashboard"
DASHBOARD_ENV_FILE="${DASHBOARD_ENV_FILE:-${ROOT_DIR}/apps/dashboard/.env.local}"
DASHBOARD_HOST="${DASHBOARD_HOST:-127.0.0.1}"
DASHBOARD_PORT="${DASHBOARD_PORT:-3000}"
DASHBOARD_LOG_FILE="${DASHBOARD_LOG_FILE:-/tmp/oracle-hygiene-dashboard-sepolia.log}"
DASHBOARD_META_FILE="${DASHBOARD_META_FILE:-/tmp/oracle-hygiene-dashboard-sepolia.meta}"

DEMO_DEPLOY_INFRA="${DEMO_DEPLOY_INFRA:-true}"
DEMO_RUN_CRE="${DEMO_RUN_CRE:-true}"
DEMO_SET_TARGET2_VERIFY_FALSE="${DEMO_SET_TARGET2_VERIFY_FALSE:-true}"
DEMO_START_DASHBOARD="${DEMO_START_DASHBOARD:-true}"
DEMO_UPDATE_DASHBOARD_ENV="${DEMO_UPDATE_DASHBOARD_ENV:-true}"

EXPLORER_TX_BASE_URL="https://sepolia.etherscan.io/tx/"

is_truthy() {
  case "$1" in
    true|TRUE|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

log() {
  echo "[demo-sepolia] $*"
}

is_port_open() {
  local host="$1"
  local port="$2"
  (echo >"/dev/tcp/${host}/${port}") >/dev/null 2>&1
}

dashboard_meta_value() {
  local key="$1"
  if [[ ! -f "${DASHBOARD_META_FILE}" ]]; then
    return 1
  fi

  grep -E "^${key}=" "${DASHBOARD_META_FILE}" | tail -n 1 | cut -d "=" -f 2-
}

write_dashboard_meta() {
  local pid="$1"
  local start_block="$2"
  cat > "${DASHBOARD_META_FILE}" <<EOF
PID=${pid}
RPC_URL=${TESTNET_RPC_URL}
ORACLE_REGISTRY=${ORACLE_REGISTRY_ADDRESS}
START_BLOCK=${start_block}
HOST=${DASHBOARD_HOST}
PORT=${DASHBOARD_PORT}
EOF
}

stop_dashboard_listener() {
  local port="$1"
  local stopped=0

  if command -v lsof >/dev/null 2>&1; then
    mapfile -t dashboard_pids < <(lsof -tiTCP:"${port}" -sTCP:LISTEN 2>/dev/null | awk '!seen[$0]++')
    if [[ "${#dashboard_pids[@]}" -gt 0 ]]; then
      kill "${dashboard_pids[@]}" >/dev/null 2>&1 || true
      stopped=1
    fi
  fi

  if [[ "${stopped}" -eq 0 ]] && command -v fuser >/dev/null 2>&1; then
    fuser -k "${port}/tcp" >/dev/null 2>&1 || true
  fi
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

require_env() {
  local name="$1"
  if [[ -z "${!name:-}" ]]; then
    echo "Missing required environment variable: ${name}" >&2
    exit 1
  fi
}

upsert_env_var() {
  local file="$1"
  local key="$2"
  local value="$3"
  local tmp_file="${file}.tmp"

  if grep -q "^${key}=" "$file"; then
    awk -v key="$key" -v value="$value" '
      $0 ~ "^" key "=" { print key "=" value; next }
      { print }
    ' "$file" > "$tmp_file"
    mv "$tmp_file" "$file"
  else
    printf '%s=%s\n' "$key" "$value" >> "$file"
  fi
}

require_cmd node
require_cmd cast
require_cmd forge
require_cmd cre
if is_truthy "$DEMO_START_DASHBOARD"; then
  require_cmd npm
fi

if [[ (-z "${TESTNET_RPC_URL:-}" || -z "${TESTNET_PRIVATE_KEY:-}") && -f "$ENV_FILE" ]]; then
  # shellcheck disable=SC1090
  set -a
  source "$ENV_FILE"
  set +a
fi

require_env TESTNET_RPC_URL
require_env TESTNET_PRIVATE_KEY

if is_truthy "$DEMO_RUN_CRE"; then
  if [[ ! -f "$CRE_ENV_FILE" ]]; then
    echo "Missing CRE env file: ${CRE_ENV_FILE}" >&2
    exit 1
  fi
fi

if is_truthy "$DEMO_DEPLOY_INFRA"; then
  "${ROOT_DIR}/scripts/sepolia-deploy-and-handoff.sh"
else
  if [[ ! -f "$HANDOFF_FILE" ]]; then
    echo "HANDOFF_FILE not found and DEMO_DEPLOY_INFRA=false: ${HANDOFF_FILE}" >&2
    exit 1
  fi
fi

"${ROOT_DIR}/scripts/sepolia-deploy-demo-targets.sh"

# shellcheck disable=SC1090
source "$TARGETS_FILE"
if [[ -z "${SEPOLIA_PROTOCOL_TARGETS:-}" ]]; then
  echo "SEPOLIA_PROTOCOL_TARGETS missing from ${TARGETS_FILE}" >&2
  exit 1
fi

SEPOLIA_PROTOCOL_TARGETS="$SEPOLIA_PROTOCOL_TARGETS" "${ROOT_DIR}/scripts/update-production-config-from-handoff.sh"

if is_truthy "$DEMO_SET_TARGET2_VERIFY_FALSE"; then
  node - "$CONFIG_FILE" <<'NODE'
const fs = require('fs')
const configPath = process.argv[2]
const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
if (Array.isArray(config.targets) && config.targets.length >= 2) {
  config.targets[1] = { ...config.targets[1], verifyFeeds: false }
}
fs.writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`)
NODE
fi

CRE_SMOKE_TX_HASH=""
if is_truthy "$DEMO_RUN_CRE"; then
  cre -R "${ROOT_DIR}/cre" -e "${CRE_ENV_FILE}" -T production-settings workflow simulate ./oracle-hygiene-scan \
    --broadcast \
    --non-interactive \
    --trigger-index 0 | tee "$CRE_LOG_FILE"

  CRE_SMOKE_TX_HASH="$(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "$CRE_LOG_FILE" | sed 's/txHash=//' | tail -n 1 || true)"
  if [[ -n "$CRE_SMOKE_TX_HASH" && -f "$HANDOFF_FILE" ]]; then
    upsert_env_var "$HANDOFF_FILE" "CRE_SMOKE_TX_HASH" "$CRE_SMOKE_TX_HASH"
    upsert_env_var "$HANDOFF_FILE" "CRE_SMOKE_TX_URL" "${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
  fi
fi

# shellcheck disable=SC1090
source "$HANDOFF_FILE"
IFS=',' read -r TARGET_A TARGET_B <<< "$SEPOLIA_PROTOCOL_TARGETS"
DASHBOARD_URL="http://${DASHBOARD_HOST}:${DASHBOARD_PORT}"
SEPOLIA_START_BLOCK_EFFECTIVE="${ORACLE_REGISTRY_DEPLOY_BLOCK:-}"
if [[ -z "${SEPOLIA_START_BLOCK_EFFECTIVE}" ]]; then
  SEPOLIA_START_BLOCK_EFFECTIVE="${NEXT_PUBLIC_SEPOLIA_START_BLOCK:-10000000}"
fi

if is_truthy "$DEMO_UPDATE_DASHBOARD_ENV"; then
  touch "$DASHBOARD_ENV_FILE"
  if [[ -n "${ORACLE_REGISTRY_ADDRESS:-}" ]]; then
    upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY" "$ORACLE_REGISTRY_ADDRESS"
  fi
  if [[ -n "${TESTNET_RPC_URL:-}" ]]; then
    upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_RPC_URL" "$TESTNET_RPC_URL"
  fi
  if [[ -n "${SEPOLIA_START_BLOCK_EFFECTIVE:-}" ]]; then
    upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_START_BLOCK" "$SEPOLIA_START_BLOCK_EFFECTIVE"
  fi
  echo "Updated dashboard env: ${DASHBOARD_ENV_FILE}"
fi

if is_truthy "$DEMO_START_DASHBOARD"; then
  SHOULD_START_DASHBOARD=1

  if is_port_open "$DASHBOARD_HOST" "$DASHBOARD_PORT"; then
    DASHBOARD_RESTART_REASON=""
    META_PID="$(dashboard_meta_value PID || true)"
    META_RPC_URL="$(dashboard_meta_value RPC_URL || true)"
    META_ORACLE_REGISTRY="$(dashboard_meta_value ORACLE_REGISTRY || true)"
    META_START_BLOCK="$(dashboard_meta_value START_BLOCK || true)"
    META_HOST="$(dashboard_meta_value HOST || true)"
    META_PORT="$(dashboard_meta_value PORT || true)"

    if [[ -z "${META_RPC_URL}" || -z "${META_ORACLE_REGISTRY}" || -z "${META_START_BLOCK}" || -z "${META_HOST}" || -z "${META_PORT}" ]]; then
      DASHBOARD_RESTART_REASON="missing dashboard metadata"
    elif [[ "${META_RPC_URL}" != "${TESTNET_RPC_URL}" ]]; then
      DASHBOARD_RESTART_REASON="RPC changed (${META_RPC_URL} -> ${TESTNET_RPC_URL})"
    elif [[ "${META_ORACLE_REGISTRY}" != "${ORACLE_REGISTRY_ADDRESS}" ]]; then
      DASHBOARD_RESTART_REASON="registry changed (${META_ORACLE_REGISTRY} -> ${ORACLE_REGISTRY_ADDRESS})"
    elif [[ "${META_START_BLOCK}" != "${SEPOLIA_START_BLOCK_EFFECTIVE}" ]]; then
      DASHBOARD_RESTART_REASON="start block changed (${META_START_BLOCK} -> ${SEPOLIA_START_BLOCK_EFFECTIVE})"
    elif [[ "${META_HOST}" != "${DASHBOARD_HOST}" || "${META_PORT}" != "${DASHBOARD_PORT}" ]]; then
      DASHBOARD_RESTART_REASON="host/port changed (${META_HOST}:${META_PORT} -> ${DASHBOARD_HOST}:${DASHBOARD_PORT})"
    fi

    if [[ -n "${DASHBOARD_RESTART_REASON}" ]]; then
      log "Restarting dashboard because ${DASHBOARD_RESTART_REASON}."
      if [[ -n "${META_PID}" ]] && kill -0 "${META_PID}" >/dev/null 2>&1; then
        kill "${META_PID}" >/dev/null 2>&1 || true
      fi
      stop_dashboard_listener "${DASHBOARD_PORT}"

      for _ in $(seq 1 20); do
        if ! is_port_open "${DASHBOARD_HOST}" "${DASHBOARD_PORT}"; then
          break
        fi
        sleep 1
      done

      if is_port_open "${DASHBOARD_HOST}" "${DASHBOARD_PORT}"; then
        echo "Failed to stop existing dashboard on ${DASHBOARD_HOST}:${DASHBOARD_PORT}." >&2
        exit 1
      fi
    else
      SHOULD_START_DASHBOARD=0
      log "Dashboard already running at ${DASHBOARD_URL} with matching config."
    fi
  fi

  if [[ "${SHOULD_START_DASHBOARD}" -eq 1 ]]; then
    if [[ ! -d "${DASHBOARD_DIR}/node_modules" ]]; then
      log "Installing dashboard dependencies in ${DASHBOARD_DIR}."
      (cd "${DASHBOARD_DIR}" && npm install)
    fi

    log "Starting dashboard at ${DASHBOARD_URL}."
    (
      cd "${DASHBOARD_DIR}"
      NEXT_PUBLIC_SEPOLIA_RPC_URL="${TESTNET_RPC_URL}" \
      NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY="${ORACLE_REGISTRY_ADDRESS}" \
      NEXT_PUBLIC_SEPOLIA_START_BLOCK="${SEPOLIA_START_BLOCK_EFFECTIVE}" \
      npm run dev -- --hostname "${DASHBOARD_HOST}" --port "${DASHBOARD_PORT}"
    ) >"${DASHBOARD_LOG_FILE}" 2>&1 &
    DASHBOARD_PID="$!"

    for _ in $(seq 1 30); do
      if is_port_open "${DASHBOARD_HOST}" "${DASHBOARD_PORT}"; then
        break
      fi
      if ! kill -0 "${DASHBOARD_PID}" >/dev/null 2>&1; then
        echo "Dashboard failed to start. See ${DASHBOARD_LOG_FILE}." >&2
        tail -n 40 "${DASHBOARD_LOG_FILE}" || true
        exit 1
      fi
      sleep 1
    done

    if ! is_port_open "${DASHBOARD_HOST}" "${DASHBOARD_PORT}"; then
      echo "Dashboard did not become reachable on ${DASHBOARD_HOST}:${DASHBOARD_PORT}." >&2
      kill "${DASHBOARD_PID}" >/dev/null 2>&1 || true
      tail -n 40 "${DASHBOARD_LOG_FILE}" || true
      exit 1
    fi

    write_dashboard_meta "${DASHBOARD_PID}" "${SEPOLIA_START_BLOCK_EFFECTIVE}"
    echo "DASHBOARD_PID=${DASHBOARD_PID}"
    echo "DASHBOARD_LOGS=${DASHBOARD_LOG_FILE}"
  fi
fi

echo
echo "SEPOLIA_DEMO_DONE=true"
echo "ORACLE_REGISTRY_ADDRESS=${ORACLE_REGISTRY_ADDRESS:-}"
echo "ORACLE_REGISTRY_RECEIVER=${ORACLE_REGISTRY_RECEIVER:-}"
echo "SEPOLIA_PROTOCOL_TARGETS=${SEPOLIA_PROTOCOL_TARGETS}"
if [[ -n "$TARGET_A" ]]; then
  echo "DASHBOARD_SHARE_LINK_A=${DASHBOARD_URL}/?network=sepolia&protocol=${TARGET_A}"
fi
if [[ -n "$TARGET_B" ]]; then
  echo "DASHBOARD_SHARE_LINK_B=${DASHBOARD_URL}/?network=sepolia&protocol=${TARGET_B}"
fi
if [[ -n "$CRE_SMOKE_TX_HASH" ]]; then
  echo "CRE_SMOKE_TX_HASH=${CRE_SMOKE_TX_HASH}"
  echo "CRE_SMOKE_TX_URL=${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
fi
echo "DASHBOARD_URL=${DASHBOARD_URL}"
echo "NEXT_STEPS=Open DASHBOARD_SHARE_LINK_A or DASHBOARD_SHARE_LINK_B and click Load reports"
