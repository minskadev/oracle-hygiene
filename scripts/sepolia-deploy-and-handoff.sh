#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARTIFACT_FILE="${ARTIFACT_FILE:-${ROOT_DIR}/deployments/sepolia-handoff.env}"
LOG_DIR="${LOG_DIR:-/tmp/oracle-hygiene-sepolia}"
RUN_CRE_SMOKE="${RUN_CRE_SMOKE:-false}"
RECEIVER_TRUSTED_CALLER="${RECEIVER_TRUSTED_CALLER:-0x0000000000000000000000000000000000000000}"
ALLOWLIST_RECEIVER="${ALLOWLIST_RECEIVER:-true}"
DASHBOARD_ENV_FILE="${DASHBOARD_ENV_FILE:-${ROOT_DIR}/apps/dashboard/.env.local}"
UPDATE_DASHBOARD_ENV="${UPDATE_DASHBOARD_ENV:-true}"
EXPLORER_TX_BASE_URL="https://sepolia.etherscan.io/tx/"
REGISTRY_BROADCAST_JSON="${ROOT_DIR}/broadcast/DeployOracleRegistryTestnet.s.sol/11155111/run-latest.json"
RECEIVER_BROADCAST_JSON="${ROOT_DIR}/broadcast/DeployOracleRegistryReceiverTestnet.s.sol/11155111/run-latest.json"

REGISTRY_LOG="${LOG_DIR}/deploy-registry.log"
RECEIVER_LOG="${LOG_DIR}/deploy-receiver.log"
ALLOWLIST_LOG="${LOG_DIR}/allowlist-receiver.log"
CRE_LOG="${LOG_DIR}/cre-smoke.log"
CRE_ENV_FILE=""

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

is_valid_address() {
  [[ "$1" =~ ^0x[0-9a-fA-F]{40}$ ]]
}

extract_tx_hash_from_log() {
  local file="$1"

  local by_label
  by_label="$(grep -Eo '(Hash:|transaction hash:)[[:space:]]*0x[0-9a-fA-F]{64}' "$file" | tail -n 1 | grep -Eo '0x[0-9a-fA-F]{64}' || true)"
  if [[ -n "$by_label" ]]; then
    echo "$by_label"
    return 0
  fi

  grep -Eo '0x[0-9a-fA-F]{64}' "$file" | tail -n 1 || true
}

extract_create_tx_hash_from_broadcast_receipts() {
  local json_file="$1"
  local contract_address="$2"
  node - "$json_file" "$contract_address" <<'NODE'
const fs = require('fs')
const [jsonPath, contractAddress] = process.argv.slice(2)
const lower = contractAddress.toLowerCase()
const data = JSON.parse(fs.readFileSync(jsonPath, 'utf8'))
const receipts = Array.isArray(data.receipts) ? data.receipts : []
const match = receipts.find((receipt) => typeof receipt.contractAddress === 'string' && receipt.contractAddress.toLowerCase() === lower)
process.stdout.write(match?.transactionHash || '')
NODE
}

extract_create_tx_block_from_broadcast_receipts() {
  local json_file="$1"
  local contract_address="$2"
  node - "$json_file" "$contract_address" <<'NODE'
const fs = require('fs')
const [jsonPath, contractAddress] = process.argv.slice(2)
const lower = contractAddress.toLowerCase()
const data = JSON.parse(fs.readFileSync(jsonPath, 'utf8'))
const receipts = Array.isArray(data.receipts) ? data.receipts : []
const match = receipts.find((receipt) => typeof receipt.contractAddress === 'string' && receipt.contractAddress.toLowerCase() === lower)
if (!match || typeof match.blockNumber !== 'string') {
  process.stdout.write('')
  process.exit(0)
}
const value = Number.parseInt(match.blockNumber, 16)
process.stdout.write(Number.isFinite(value) ? String(value) : '')
NODE
}

extract_call_tx_hash_to_address_from_broadcast_receipts() {
  local json_file="$1"
  local to_address="$2"
  node - "$json_file" "$to_address" <<'NODE'
const fs = require('fs')
const [jsonPath, toAddress] = process.argv.slice(2)
const lower = toAddress.toLowerCase()
const data = JSON.parse(fs.readFileSync(jsonPath, 'utf8'))
const receipts = Array.isArray(data.receipts) ? data.receipts : []
const match = receipts.find((receipt) => typeof receipt.to === 'string' && receipt.to.toLowerCase() === lower && (receipt.contractAddress === null || receipt.contractAddress === ''))
process.stdout.write(match?.transactionHash || '')
NODE
}

extract_registry_address() {
  grep -Eo 'OracleRegistry deployed to 0x[0-9a-fA-F]{40}' "$1" | tail -n 1 | awk '{print $4}'
}

extract_receiver_address() {
  grep -Eo 'OracleRegistryReceiver deployed to 0x[0-9a-fA-F]{40}' "$1" | tail -n 1 | awk '{print $4}'
}

cleanup() {
  if [[ -n "$CRE_ENV_FILE" && -f "$CRE_ENV_FILE" ]]; then
    rm -f "$CRE_ENV_FILE" || true
  fi
}
trap cleanup EXIT

require_cmd forge
require_cmd cast
if is_truthy "$RUN_CRE_SMOKE"; then
  require_cmd cre
fi

require_env TESTNET_RPC_URL
require_env TESTNET_PRIVATE_KEY

mkdir -p "$(dirname "$ARTIFACT_FILE")" "$LOG_DIR"

forge script script/DeployOracleRegistryTestnet.s.sol:DeployOracleRegistryTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast 2>&1 | tee "$REGISTRY_LOG"

ORACLE_REGISTRY_ADDRESS="$(extract_registry_address "$REGISTRY_LOG")"
ORACLE_REGISTRY_DEPLOY_TX_HASH="$(extract_tx_hash_from_log "$REGISTRY_LOG")"
ORACLE_REGISTRY_DEPLOY_BLOCK=""

if ! is_valid_address "$ORACLE_REGISTRY_ADDRESS"; then
  echo "Failed to parse OracleRegistry address from ${REGISTRY_LOG}" >&2
  exit 1
fi
if [[ -f "$REGISTRY_BROADCAST_JSON" ]]; then
  parsed_hash="$(extract_create_tx_hash_from_broadcast_receipts "$REGISTRY_BROADCAST_JSON" "$ORACLE_REGISTRY_ADDRESS")"
  if [[ -n "$parsed_hash" ]]; then
    ORACLE_REGISTRY_DEPLOY_TX_HASH="$parsed_hash"
  fi
  parsed_block="$(extract_create_tx_block_from_broadcast_receipts "$REGISTRY_BROADCAST_JSON" "$ORACLE_REGISTRY_ADDRESS")"
  if [[ -n "$parsed_block" ]]; then
    ORACLE_REGISTRY_DEPLOY_BLOCK="$parsed_block"
  fi
fi

ORACLE_REGISTRY_ADDRESS="$ORACLE_REGISTRY_ADDRESS" \
RECEIVER_TRUSTED_CALLER="$RECEIVER_TRUSTED_CALLER" \
ALLOWLIST_RECEIVER="$ALLOWLIST_RECEIVER" \
forge script script/DeployOracleRegistryReceiverTestnet.s.sol:DeployOracleRegistryReceiverTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast 2>&1 | tee "$RECEIVER_LOG"

ORACLE_REGISTRY_RECEIVER="$(extract_receiver_address "$RECEIVER_LOG")"
ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_HASH="$(extract_tx_hash_from_log "$RECEIVER_LOG")"

if ! is_valid_address "$ORACLE_REGISTRY_RECEIVER"; then
  echo "Failed to parse OracleRegistryReceiver address from ${RECEIVER_LOG}" >&2
  exit 1
fi
if [[ -f "$RECEIVER_BROADCAST_JSON" ]]; then
  parsed_hash="$(extract_create_tx_hash_from_broadcast_receipts "$RECEIVER_BROADCAST_JSON" "$ORACLE_REGISTRY_RECEIVER")"
  if [[ -n "$parsed_hash" ]]; then
    ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_HASH="$parsed_hash"
  fi
fi

RECEIVER_REPORTER_ALLOWLISTED="$(cast call "$ORACLE_REGISTRY_ADDRESS" "isReporter(address)(bool)" "$ORACLE_REGISTRY_RECEIVER" --rpc-url "$TESTNET_RPC_URL" | tr -d '\n[:space:]')"
REPORTER_ALLOWLIST_TX_HASH=""
if [[ "$RECEIVER_REPORTER_ALLOWLISTED" == "true" ]] && is_truthy "$ALLOWLIST_RECEIVER" && [[ -f "$RECEIVER_BROADCAST_JSON" ]]; then
  parsed_allowlist_hash="$(extract_call_tx_hash_to_address_from_broadcast_receipts "$RECEIVER_BROADCAST_JSON" "$ORACLE_REGISTRY_ADDRESS")"
  if [[ -n "$parsed_allowlist_hash" ]]; then
    REPORTER_ALLOWLIST_TX_HASH="$parsed_allowlist_hash"
  fi
fi

if [[ "$RECEIVER_REPORTER_ALLOWLISTED" != "true" ]]; then
  require_env ORACLE_REGISTRY_OWNER_PRIVATE_KEY
  cast send "$ORACLE_REGISTRY_ADDRESS" "setReporter(address,bool)" "$ORACLE_REGISTRY_RECEIVER" true \
    --rpc-url "$TESTNET_RPC_URL" \
    --private-key "$ORACLE_REGISTRY_OWNER_PRIVATE_KEY" 2>&1 | tee "$ALLOWLIST_LOG"

  REPORTER_ALLOWLIST_TX_HASH="$(extract_tx_hash_from_log "$ALLOWLIST_LOG")"
  RECEIVER_REPORTER_ALLOWLISTED="$(cast call "$ORACLE_REGISTRY_ADDRESS" "isReporter(address)(bool)" "$ORACLE_REGISTRY_RECEIVER" --rpc-url "$TESTNET_RPC_URL" | tr -d '\n[:space:]')"
fi

CRE_SMOKE_TX_HASH=""
if is_truthy "$RUN_CRE_SMOKE"; then
  require_env CRE_ETH_PRIVATE_KEY
  CRE_PRIVATE_KEY_HEX="${CRE_ETH_PRIVATE_KEY#0x}"
  if [[ ! "$CRE_PRIVATE_KEY_HEX" =~ ^[0-9a-fA-F]{64}$ ]]; then
    echo "CRE_ETH_PRIVATE_KEY must be 64 hex chars (with or without 0x)." >&2
    exit 1
  fi

  CRE_ENV_FILE="$(mktemp /tmp/oracle-hygiene-cre-env.XXXXXX)"
  cat > "$CRE_ENV_FILE" <<ENVEOF
CRE_ETH_PRIVATE_KEY=${CRE_PRIVATE_KEY_HEX}
ENVEOF

  cre -R "${ROOT_DIR}/cre" -e "$CRE_ENV_FILE" -T production-settings workflow simulate "${ROOT_DIR}/cre/oracle-hygiene-scan" \
    --broadcast \
    --non-interactive \
    --trigger-index 0 | tee "$CRE_LOG"

  CRE_SMOKE_TX_HASH="$(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "$CRE_LOG" | sed 's/txHash=//' | head -n 1 || true)"
fi

ORACLE_REGISTRY_DEPLOY_TX_URL=""
ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_URL=""
REPORTER_ALLOWLIST_TX_URL=""
CRE_SMOKE_TX_URL=""

if [[ -n "$ORACLE_REGISTRY_DEPLOY_TX_HASH" ]]; then
  ORACLE_REGISTRY_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${ORACLE_REGISTRY_DEPLOY_TX_HASH}"
fi
if [[ -n "$ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_HASH" ]]; then
  ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_HASH}"
fi
if [[ -n "$REPORTER_ALLOWLIST_TX_HASH" ]]; then
  REPORTER_ALLOWLIST_TX_URL="${EXPLORER_TX_BASE_URL}${REPORTER_ALLOWLIST_TX_HASH}"
fi
if [[ -n "$CRE_SMOKE_TX_HASH" ]]; then
  CRE_SMOKE_TX_URL="${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
fi

UPDATED_AT_UTC="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

cat > "$ARTIFACT_FILE" <<EOF2
NETWORK=sepolia
CHAIN_ID=11155111
UPDATED_AT_UTC=${UPDATED_AT_UTC}

ORACLE_REGISTRY_ADDRESS=${ORACLE_REGISTRY_ADDRESS}
ORACLE_REGISTRY_DEPLOY_TX_HASH=${ORACLE_REGISTRY_DEPLOY_TX_HASH}
ORACLE_REGISTRY_DEPLOY_TX_URL=${ORACLE_REGISTRY_DEPLOY_TX_URL}
ORACLE_REGISTRY_DEPLOY_BLOCK=${ORACLE_REGISTRY_DEPLOY_BLOCK}

ORACLE_REGISTRY_RECEIVER=${ORACLE_REGISTRY_RECEIVER}
ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_HASH=${ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_HASH}
ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_URL=${ORACLE_REGISTRY_RECEIVER_DEPLOY_TX_URL}

RECEIVER_TRUSTED_CALLER=${RECEIVER_TRUSTED_CALLER}
RECEIVER_REPORTER_ALLOWLISTED=${RECEIVER_REPORTER_ALLOWLISTED}
REPORTER_ALLOWLIST_TX_HASH=${REPORTER_ALLOWLIST_TX_HASH}
REPORTER_ALLOWLIST_TX_URL=${REPORTER_ALLOWLIST_TX_URL}

CRE_SMOKE_TX_HASH=${CRE_SMOKE_TX_HASH}
CRE_SMOKE_TX_URL=${CRE_SMOKE_TX_URL}
EOF2

if is_truthy "$UPDATE_DASHBOARD_ENV"; then
  touch "$DASHBOARD_ENV_FILE"
  upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY" "$ORACLE_REGISTRY_ADDRESS"
  upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_RPC_URL" "$TESTNET_RPC_URL"
  if [[ -n "$ORACLE_REGISTRY_DEPLOY_BLOCK" ]]; then
    upsert_env_var "$DASHBOARD_ENV_FILE" "NEXT_PUBLIC_SEPOLIA_START_BLOCK" "$ORACLE_REGISTRY_DEPLOY_BLOCK"
  fi
  echo "Updated dashboard env: ${DASHBOARD_ENV_FILE}"
fi

echo "Wrote handoff artifact: ${ARTIFACT_FILE}"
echo "ORACLE_REGISTRY_ADDRESS=${ORACLE_REGISTRY_ADDRESS}"
echo "ORACLE_REGISTRY_RECEIVER=${ORACLE_REGISTRY_RECEIVER}"
if [[ -n "$CRE_SMOKE_TX_HASH" ]]; then
  echo "CRE_SMOKE_TX_HASH=${CRE_SMOKE_TX_HASH}"
fi
