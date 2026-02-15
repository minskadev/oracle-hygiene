#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HANDOFF_FILE="${HANDOFF_FILE:-${ROOT_DIR}/deployments/sepolia-handoff.env}"
TARGETS_FILE="${TARGETS_FILE:-${ROOT_DIR}/deployments/sepolia-demo-targets.env}"
CONFIG_FILE="${CONFIG_FILE:-${ROOT_DIR}/cre/oracle-hygiene-scan/config.production.json}"
CRE_ENV_FILE="${CRE_ENV_FILE:-${ROOT_DIR}/cre/.env}"
CRE_LOG_FILE="${CRE_LOG_FILE:-/tmp/oracle-hygiene-sepolia-demo.log}"
DASHBOARD_ENV_FILE="${DASHBOARD_ENV_FILE:-${ROOT_DIR}/apps/dashboard/.env}"

DEMO_DEPLOY_INFRA="${DEMO_DEPLOY_INFRA:-true}"
DEMO_RUN_CRE="${DEMO_RUN_CRE:-true}"
DEMO_SET_TARGET2_VERIFY_FALSE="${DEMO_SET_TARGET2_VERIFY_FALSE:-true}"
DEMO_UPDATE_DASHBOARD_ENV="${DEMO_UPDATE_DASHBOARD_ENV:-true}"

EXPLORER_TX_BASE_URL="https://sepolia.etherscan.io/tx/"

is_truthy() {
  case "$1" in
    true|TRUE|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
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

if is_truthy "$DEMO_UPDATE_DASHBOARD_ENV"; then
  touch "$DASHBOARD_ENV_FILE"
  if [[ -n "${ORACLE_REGISTRY_ADDRESS:-}" ]]; then
    upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY" "$ORACLE_REGISTRY_ADDRESS"
  fi
  if [[ -n "${TESTNET_RPC_URL:-}" ]]; then
    upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_RPC_URL" "$TESTNET_RPC_URL"
  fi
  echo "Updated dashboard env: ${DASHBOARD_ENV_FILE}"
fi

echo
echo "SEPOLIA_DEMO_DONE=true"
echo "ORACLE_REGISTRY_ADDRESS=${ORACLE_REGISTRY_ADDRESS:-}"
echo "ORACLE_REGISTRY_RECEIVER=${ORACLE_REGISTRY_RECEIVER:-}"
echo "SEPOLIA_PROTOCOL_TARGETS=${SEPOLIA_PROTOCOL_TARGETS}"
if [[ -n "$TARGET_A" ]]; then
  echo "DASHBOARD_SHARE_LINK_A=http://localhost:3000/?network=sepolia&protocol=${TARGET_A}"
fi
if [[ -n "$TARGET_B" ]]; then
  echo "DASHBOARD_SHARE_LINK_B=http://localhost:3000/?network=sepolia&protocol=${TARGET_B}"
fi
if [[ -n "$CRE_SMOKE_TX_HASH" ]]; then
  echo "CRE_SMOKE_TX_HASH=${CRE_SMOKE_TX_HASH}"
  echo "CRE_SMOKE_TX_URL=${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
fi
