#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HANDOFF_FILE="${HANDOFF_FILE:-${ROOT_DIR}/deployments/sepolia-handoff.env}"
CONFIG_FILE="${CONFIG_FILE:-${ROOT_DIR}/cre/oracle-hygiene-scan/config.production.json}"
SEPOLIA_PROTOCOL_TARGETS="${SEPOLIA_PROTOCOL_TARGETS:-}"
SEPOLIA_ADAPTER_TYPE="${SEPOLIA_ADAPTER_TYPE:-abi-getter}"
SEPOLIA_PROTOCOL_ADAPTERS="${SEPOLIA_PROTOCOL_ADAPTERS:-}"

if [[ ! -f "$HANDOFF_FILE" ]]; then
  echo "Missing handoff file: ${HANDOFF_FILE}" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$HANDOFF_FILE"

if [[ -z "${ORACLE_REGISTRY_RECEIVER:-}" ]]; then
  echo "ORACLE_REGISTRY_RECEIVER is missing from ${HANDOFF_FILE}" >&2
  exit 1
fi

if [[ -z "$SEPOLIA_PROTOCOL_TARGETS" ]]; then
  echo "Set SEPOLIA_PROTOCOL_TARGETS to a comma-separated list of protocol addresses." >&2
  echo "Example: SEPOLIA_PROTOCOL_TARGETS=0xabc...,0xdef..." >&2
  exit 1
fi

node - "$CONFIG_FILE" "$ORACLE_REGISTRY_RECEIVER" "${ORACLE_REGISTRY_ADDRESS:-}" "$SEPOLIA_PROTOCOL_TARGETS" "$SEPOLIA_ADAPTER_TYPE" "$SEPOLIA_PROTOCOL_ADAPTERS" <<'NODE'
const fs = require('fs')
const [configPath, receiver, registry, targetsCsv, adapterType, protocolAdaptersCsv] = process.argv.slice(2)

const isAddress = (value) => /^0x[a-fA-F0-9]{40}$/.test(value)

if (!isAddress(receiver)) {
  throw new Error(`Invalid ORACLE_REGISTRY_RECEIVER: ${receiver}`)
}

if (registry && !isAddress(registry)) {
  throw new Error(`Invalid ORACLE_REGISTRY_ADDRESS: ${registry}`)
}

const rawTargets = targetsCsv
  .split(',')
  .map((item) => item.trim())
  .filter((item) => item.length > 0)

if (rawTargets.length === 0) {
  throw new Error('No targets parsed from SEPOLIA_PROTOCOL_TARGETS')
}

for (const target of rawTargets) {
  if (!isAddress(target)) {
    throw new Error(`Invalid protocol target address: ${target}`)
  }
}

const normalizeAdapter = (value) => String(value || '').trim().toLowerCase()

const toAdapter = (value) => {
  const normalized = normalizeAdapter(value)
  if (normalized === 'protocol-demo') {
    return { type: 'protocol', name: 'demo' }
  }

  if (normalized === 'abi-getter' || normalized.length === 0) {
    return { type: 'abi-getter' }
  }

  if (normalized === 'static') {
    throw new Error(
      'Adapter type "static" is not supported by this sync script because it requires explicit feed lists. Use "abi-getter" or "protocol-demo", or edit config.production.json manually.',
    )
  }

  throw new Error(`Unsupported adapter type: ${value}`)
}

const perTargetAdapters = protocolAdaptersCsv
  ? protocolAdaptersCsv
      .split(',')
      .map((item) => item.trim())
      .filter((item) => item.length > 0)
  : []

if (perTargetAdapters.length > 0 && perTargetAdapters.length !== rawTargets.length) {
  throw new Error(
    `SEPOLIA_PROTOCOL_ADAPTERS count (${perTargetAdapters.length}) does not match SEPOLIA_PROTOCOL_TARGETS count (${rawTargets.length})`,
  )
}

toAdapter(adapterType)
for (const adapter of perTargetAdapters) {
  toAdapter(adapter)
}

const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
config.evm = {
  ...(config.evm || {}),
  chainSelectorName: 'ethereum-testnet-sepolia',
  isTestnet: true,
  registryAddress: registry || config?.evm?.registryAddress,
  reportReceiverAddress: receiver,
  gasLimit: String(config?.evm?.gasLimit || '800000'),
}

config.verifyFeeds = true
config.targets = rawTargets.map((protocolAddress, index) => ({
  chainId: 11155111,
  protocolAddress,
  label: `sepolia-target-${index + 1}`,
  adapter: toAdapter(perTargetAdapters[index] || adapterType),
}))

fs.writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`)
NODE

echo "Updated ${CONFIG_FILE}"
echo "Next dashboard env values:"
echo "NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY=${ORACLE_REGISTRY_ADDRESS:-}" 
echo "NEXT_PUBLIC_SEPOLIA_RPC_URL=<your sepolia rpc url>"
