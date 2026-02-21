#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ARTIFACT_FILE="${ARTIFACT_FILE:-${ROOT_DIR}/deployments/sepolia-demo-targets.env}"
LOG_DIR="${LOG_DIR:-/tmp/oracle-hygiene-sepolia-demo-targets}"
LOG_FILE="${LOG_DIR}/deploy.log"
BROADCAST_JSON="${ROOT_DIR}/broadcast/DeploySepoliaDemoTargets.s.sol/11155111/run-latest.json"
EXPLORER_TX_BASE_URL="https://sepolia.etherscan.io/tx/"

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

is_valid_address() {
  [[ "$1" =~ ^0x[0-9a-fA-F]{40}$ ]]
}

extract_address() {
  local key="$1"
  grep -Eo "${key}=0x[0-9a-fA-F]{40}" "${LOG_FILE}" | tail -n 1 | cut -d "=" -f 2
}

extract_scalar() {
  local key="$1"
  grep -E "${key}=" "${LOG_FILE}" | tail -n 1 | sed -nE "s/.*${key}=[[:space:]]*([^[:space:]]+).*/\\1/p"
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

require_cmd forge
require_cmd node
require_env TESTNET_RPC_URL
require_env TESTNET_PRIVATE_KEY

mkdir -p "$(dirname "${ARTIFACT_FILE}")" "${LOG_DIR}"

forge script script/DeploySepoliaDemoTargets.s.sol:DeploySepoliaDemoTargets \
  --rpc-url "${TESTNET_RPC_URL}" \
  --broadcast 2>&1 | tee "${LOG_FILE}"

COMPLIANT_PROTOCOL="$(extract_address DEMO_SEPOLIA_COMPLIANT_PROTOCOL)"
NON_COMPLIANT_PROTOCOL="$(extract_address DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL)"
MIXED_PROTOCOL="$(extract_address DEMO_SEPOLIA_MIXED_PROTOCOL)"
COMPLIANT_FEED="$(extract_address DEMO_SEPOLIA_COMPLIANT_FEED)"
NON_COMPLIANT_FEED="$(extract_address DEMO_SEPOLIA_NON_COMPLIANT_FEED)"
DEPRECATED_OVERRIDE_FEED="$(extract_address DEMO_SEPOLIA_DEPRECATED_OVERRIDE_FEED)"
MIXED_NON_COMPLIANT_FEED="$(extract_address DEMO_SEPOLIA_MIXED_NON_COMPLIANT_FEED)"
HEALTHY_HEARTBEAT_FEED="$(extract_address DEMO_SEPOLIA_HEALTHY_HEARTBEAT_FEED)"
STALE_HEARTBEAT_FEED="$(extract_address DEMO_SEPOLIA_STALE_HEARTBEAT_FEED)"
FEEDS_MUTABLE="$(extract_scalar DEMO_SEPOLIA_FEEDS_MUTABLE || true)"
HEARTBEAT_SECONDS="$(extract_scalar DEMO_SEPOLIA_HEARTBEAT_SECONDS || true)"

if [[ -z "${HEALTHY_HEARTBEAT_FEED}" ]]; then
  HEALTHY_HEARTBEAT_FEED="${COMPLIANT_FEED}"
fi
if [[ -z "${DEPRECATED_OVERRIDE_FEED}" ]]; then
  DEPRECATED_OVERRIDE_FEED="${NON_COMPLIANT_FEED}"
fi
if [[ -z "${MIXED_NON_COMPLIANT_FEED}" ]]; then
  MIXED_NON_COMPLIANT_FEED="${STALE_HEARTBEAT_FEED}"
fi
if [[ -z "${STALE_HEARTBEAT_FEED}" ]]; then
  STALE_HEARTBEAT_FEED="${MIXED_NON_COMPLIANT_FEED}"
fi
if [[ -z "${FEEDS_MUTABLE}" ]]; then
  FEEDS_MUTABLE="false"
fi
if [[ -z "${HEARTBEAT_SECONDS}" ]]; then
  HEARTBEAT_SECONDS="3600"
fi

if ! is_valid_address "${COMPLIANT_PROTOCOL}" || ! is_valid_address "${NON_COMPLIANT_PROTOCOL}" || ! is_valid_address "${MIXED_PROTOCOL}" || ! is_valid_address "${COMPLIANT_FEED}" || ! is_valid_address "${NON_COMPLIANT_FEED}" || ! is_valid_address "${DEPRECATED_OVERRIDE_FEED}" || ! is_valid_address "${MIXED_NON_COMPLIANT_FEED}" || ! is_valid_address "${HEALTHY_HEARTBEAT_FEED}" || ! is_valid_address "${STALE_HEARTBEAT_FEED}"; then
  echo "Failed to parse deploy outputs from ${LOG_FILE}" >&2
  exit 1
fi

COMPLIANT_DEPLOY_TX_HASH=""
NON_COMPLIANT_DEPLOY_TX_HASH=""
MIXED_DEPLOY_TX_HASH=""
HEALTHY_FEED_DEPLOY_TX_HASH=""
STALE_FEED_DEPLOY_TX_HASH=""
if [[ -f "${BROADCAST_JSON}" ]]; then
  COMPLIANT_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${COMPLIANT_PROTOCOL}")"
  NON_COMPLIANT_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${NON_COMPLIANT_PROTOCOL}")"
  MIXED_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${MIXED_PROTOCOL}")"
  HEALTHY_FEED_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${HEALTHY_HEARTBEAT_FEED}")"
  STALE_FEED_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${STALE_HEARTBEAT_FEED}")"
fi

COMPLIANT_DEPLOY_TX_URL=""
NON_COMPLIANT_DEPLOY_TX_URL=""
MIXED_DEPLOY_TX_URL=""
HEALTHY_FEED_DEPLOY_TX_URL=""
STALE_FEED_DEPLOY_TX_URL=""
if [[ -n "${COMPLIANT_DEPLOY_TX_HASH}" ]]; then
  COMPLIANT_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${COMPLIANT_DEPLOY_TX_HASH}"
fi
if [[ -n "${NON_COMPLIANT_DEPLOY_TX_HASH}" ]]; then
  NON_COMPLIANT_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${NON_COMPLIANT_DEPLOY_TX_HASH}"
fi
if [[ -n "${MIXED_DEPLOY_TX_HASH}" ]]; then
  MIXED_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${MIXED_DEPLOY_TX_HASH}"
fi
if [[ -n "${HEALTHY_FEED_DEPLOY_TX_HASH}" ]]; then
  HEALTHY_FEED_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${HEALTHY_FEED_DEPLOY_TX_HASH}"
fi
if [[ -n "${STALE_FEED_DEPLOY_TX_HASH}" ]]; then
  STALE_FEED_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${STALE_FEED_DEPLOY_TX_HASH}"
fi

UPDATED_AT_UTC="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
# Keep exactly two targets:
# 1) mixed protocol (one compliant + one non-compliant feed)
# 2) non-compliant protocol (stale heartbeat feed)
SEPOLIA_PROTOCOL_TARGETS="${MIXED_PROTOCOL},${NON_COMPLIANT_PROTOCOL}"
SEPOLIA_PROTOCOL_ADAPTERS="protocol-demo,abi-getter"

cat > "${ARTIFACT_FILE}" <<EOF
NETWORK=sepolia
CHAIN_ID=11155111
UPDATED_AT_UTC=${UPDATED_AT_UTC}

DEMO_SEPOLIA_COMPLIANT_PROTOCOL=${COMPLIANT_PROTOCOL}
DEMO_SEPOLIA_COMPLIANT_FEED=${COMPLIANT_FEED}
DEMO_SEPOLIA_COMPLIANT_DEPLOY_TX_HASH=${COMPLIANT_DEPLOY_TX_HASH}
DEMO_SEPOLIA_COMPLIANT_DEPLOY_TX_URL=${COMPLIANT_DEPLOY_TX_URL}
DEMO_SEPOLIA_HEALTHY_HEARTBEAT_FEED=${HEALTHY_HEARTBEAT_FEED}
DEMO_SEPOLIA_HEALTHY_FEED_DEPLOY_TX_HASH=${HEALTHY_FEED_DEPLOY_TX_HASH}
DEMO_SEPOLIA_HEALTHY_FEED_DEPLOY_TX_URL=${HEALTHY_FEED_DEPLOY_TX_URL}

DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL=${NON_COMPLIANT_PROTOCOL}
DEMO_SEPOLIA_NON_COMPLIANT_FEED=${NON_COMPLIANT_FEED}
DEMO_SEPOLIA_NON_COMPLIANT_DEPLOY_TX_HASH=${NON_COMPLIANT_DEPLOY_TX_HASH}
DEMO_SEPOLIA_NON_COMPLIANT_DEPLOY_TX_URL=${NON_COMPLIANT_DEPLOY_TX_URL}
DEMO_SEPOLIA_DEPRECATED_OVERRIDE_FEED=${DEPRECATED_OVERRIDE_FEED}
DEMO_SEPOLIA_MIXED_PROTOCOL=${MIXED_PROTOCOL}
DEMO_SEPOLIA_MIXED_DEPLOY_TX_HASH=${MIXED_DEPLOY_TX_HASH}
DEMO_SEPOLIA_MIXED_DEPLOY_TX_URL=${MIXED_DEPLOY_TX_URL}
DEMO_SEPOLIA_MIXED_COMPLIANT_FEED=${HEALTHY_HEARTBEAT_FEED}
DEMO_SEPOLIA_MIXED_NON_COMPLIANT_FEED=${MIXED_NON_COMPLIANT_FEED}
DEMO_SEPOLIA_STALE_HEARTBEAT_FEED=${MIXED_NON_COMPLIANT_FEED}
DEMO_SEPOLIA_STALE_FEED_DEPLOY_TX_HASH=${STALE_FEED_DEPLOY_TX_HASH}
DEMO_SEPOLIA_STALE_FEED_DEPLOY_TX_URL=${STALE_FEED_DEPLOY_TX_URL}
DEMO_SEPOLIA_HEARTBEAT_SECONDS=${HEARTBEAT_SECONDS}
DEMO_SEPOLIA_FEEDS_MUTABLE=${FEEDS_MUTABLE}

SEPOLIA_PROTOCOL_TARGETS=${SEPOLIA_PROTOCOL_TARGETS}
SEPOLIA_PROTOCOL_ADAPTERS=${SEPOLIA_PROTOCOL_ADAPTERS}
EOF

echo "Wrote demo target artifact: ${ARTIFACT_FILE}"
echo "DEMO_SEPOLIA_COMPLIANT_PROTOCOL=${COMPLIANT_PROTOCOL}"
echo "DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL=${NON_COMPLIANT_PROTOCOL}"
echo "DEMO_SEPOLIA_DEPRECATED_OVERRIDE_FEED=${DEPRECATED_OVERRIDE_FEED}"
echo "DEMO_SEPOLIA_MIXED_PROTOCOL=${MIXED_PROTOCOL}"
echo "DEMO_SEPOLIA_HEALTHY_HEARTBEAT_FEED=${HEALTHY_HEARTBEAT_FEED}"
echo "DEMO_SEPOLIA_STALE_HEARTBEAT_FEED=${MIXED_NON_COMPLIANT_FEED}"
echo "DEMO_SEPOLIA_MIXED_COMPLIANT_FEED=${HEALTHY_HEARTBEAT_FEED}"
echo "DEMO_SEPOLIA_MIXED_NON_COMPLIANT_FEED=${MIXED_NON_COMPLIANT_FEED}"
echo "DEMO_SEPOLIA_HEARTBEAT_SECONDS=${HEARTBEAT_SECONDS}"
echo "SEPOLIA_PROTOCOL_TARGETS=${SEPOLIA_PROTOCOL_TARGETS}"
echo "SEPOLIA_PROTOCOL_ADAPTERS=${SEPOLIA_PROTOCOL_ADAPTERS}"
echo
echo "Next step:"
echo "SEPOLIA_PROTOCOL_TARGETS=\"${SEPOLIA_PROTOCOL_TARGETS}\" SEPOLIA_PROTOCOL_ADAPTERS=\"${SEPOLIA_PROTOCOL_ADAPTERS}\" ./scripts/update-production-config-from-handoff.sh"
