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
COMPLIANT_FEED="$(extract_address DEMO_SEPOLIA_COMPLIANT_FEED)"
NON_COMPLIANT_FEED="$(extract_address DEMO_SEPOLIA_NON_COMPLIANT_FEED)"

if ! is_valid_address "${COMPLIANT_PROTOCOL}" || ! is_valid_address "${NON_COMPLIANT_PROTOCOL}" || ! is_valid_address "${COMPLIANT_FEED}" || ! is_valid_address "${NON_COMPLIANT_FEED}"; then
  echo "Failed to parse deploy outputs from ${LOG_FILE}" >&2
  exit 1
fi

COMPLIANT_DEPLOY_TX_HASH=""
NON_COMPLIANT_DEPLOY_TX_HASH=""
if [[ -f "${BROADCAST_JSON}" ]]; then
  COMPLIANT_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${COMPLIANT_PROTOCOL}")"
  NON_COMPLIANT_DEPLOY_TX_HASH="$(extract_create_tx_hash_from_broadcast_receipts "${BROADCAST_JSON}" "${NON_COMPLIANT_PROTOCOL}")"
fi

COMPLIANT_DEPLOY_TX_URL=""
NON_COMPLIANT_DEPLOY_TX_URL=""
if [[ -n "${COMPLIANT_DEPLOY_TX_HASH}" ]]; then
  COMPLIANT_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${COMPLIANT_DEPLOY_TX_HASH}"
fi
if [[ -n "${NON_COMPLIANT_DEPLOY_TX_HASH}" ]]; then
  NON_COMPLIANT_DEPLOY_TX_URL="${EXPLORER_TX_BASE_URL}${NON_COMPLIANT_DEPLOY_TX_HASH}"
fi

UPDATED_AT_UTC="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
SEPOLIA_PROTOCOL_TARGETS="${COMPLIANT_PROTOCOL},${NON_COMPLIANT_PROTOCOL}"

cat > "${ARTIFACT_FILE}" <<EOF
NETWORK=sepolia
CHAIN_ID=11155111
UPDATED_AT_UTC=${UPDATED_AT_UTC}

DEMO_SEPOLIA_COMPLIANT_PROTOCOL=${COMPLIANT_PROTOCOL}
DEMO_SEPOLIA_COMPLIANT_FEED=${COMPLIANT_FEED}
DEMO_SEPOLIA_COMPLIANT_DEPLOY_TX_HASH=${COMPLIANT_DEPLOY_TX_HASH}
DEMO_SEPOLIA_COMPLIANT_DEPLOY_TX_URL=${COMPLIANT_DEPLOY_TX_URL}

DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL=${NON_COMPLIANT_PROTOCOL}
DEMO_SEPOLIA_NON_COMPLIANT_FEED=${NON_COMPLIANT_FEED}
DEMO_SEPOLIA_NON_COMPLIANT_DEPLOY_TX_HASH=${NON_COMPLIANT_DEPLOY_TX_HASH}
DEMO_SEPOLIA_NON_COMPLIANT_DEPLOY_TX_URL=${NON_COMPLIANT_DEPLOY_TX_URL}

SEPOLIA_PROTOCOL_TARGETS=${SEPOLIA_PROTOCOL_TARGETS}
EOF

echo "Wrote demo target artifact: ${ARTIFACT_FILE}"
echo "DEMO_SEPOLIA_COMPLIANT_PROTOCOL=${COMPLIANT_PROTOCOL}"
echo "DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL=${NON_COMPLIANT_PROTOCOL}"
echo "SEPOLIA_PROTOCOL_TARGETS=${SEPOLIA_PROTOCOL_TARGETS}"
echo
echo "Next step:"
echo "SEPOLIA_PROTOCOL_TARGETS=\"${SEPOLIA_PROTOCOL_TARGETS}\" ./scripts/update-production-config-from-handoff.sh"
