#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-${ROOT_DIR}/.env}"
HANDOFF_FILE="${HANDOFF_FILE:-${ROOT_DIR}/deployments/sepolia-handoff.env}"
TARGETS_FILE="${TARGETS_FILE:-${ROOT_DIR}/deployments/sepolia-demo-targets.env}"
CONFIG_FILE="${CONFIG_FILE:-${ROOT_DIR}/cre/oracle-hygiene-scan/config.production.json}"
CRE_ENV_FILE="${CRE_ENV_FILE:-${ROOT_DIR}/cre/.env}"
CRE_RUNTIME_ENV_FILE=""
CRE_LOG_FILE="${CRE_LOG_FILE:-/tmp/oracle-hygiene-sepolia-demo.log}"
INCIDENT_TRIGGER_LOG_FILE="${INCIDENT_TRIGGER_LOG_FILE:-/tmp/oracle-hygiene-sepolia-incident.log}"
DASHBOARD_DIR="${ROOT_DIR}/apps/dashboard"
DASHBOARD_ENV_FILE="${DASHBOARD_ENV_FILE:-${ROOT_DIR}/apps/dashboard/.env.local}"
DASHBOARD_HOST="${DASHBOARD_HOST:-127.0.0.1}"
DASHBOARD_PORT="${DASHBOARD_PORT:-3000}"
DASHBOARD_LOG_FILE="${DASHBOARD_LOG_FILE:-/tmp/oracle-hygiene-dashboard-sepolia.log}"
DASHBOARD_META_FILE="${DASHBOARD_META_FILE:-/tmp/oracle-hygiene-dashboard-sepolia.meta}"

DEMO_DEPLOY_INFRA="${DEMO_DEPLOY_INFRA:-true}"
DEMO_RUN_CRE="${DEMO_RUN_CRE:-true}"
DEMO_RUN_INCIDENT_TRIGGER="${DEMO_RUN_INCIDENT_TRIGGER:-true}"
DEMO_SET_TARGET2_VERIFY_FALSE="${DEMO_SET_TARGET2_VERIFY_FALSE:-false}"
DEMO_START_DASHBOARD="${DEMO_START_DASHBOARD:-true}"
DEMO_UPDATE_DASHBOARD_ENV="${DEMO_UPDATE_DASHBOARD_ENV:-true}"
DEMO_DEPRECATION_OVERRIDES_ENABLED="${DEMO_DEPRECATION_OVERRIDES_ENABLED:-true}"
DEMO_TEMP_ALLOWLIST_RECEIVER_REPORTER="${DEMO_TEMP_ALLOWLIST_RECEIVER_REPORTER:-true}"

DEMO_RECEIVER_REPORTER_TEMP_ENABLED="false"
DEMO_RECEIVER_REPORTER_ENABLE_TX_HASH=""
DEMO_RECEIVER_REPORTER_DISABLE_TX_HASH=""
DEMO_RECEIVER_REPORTER_OWNER_PRIVATE_KEY=""

EXPLORER_TX_BASE_URL="https://sepolia.etherscan.io/tx/"
ORACLE_STATUS_UPDATED_TOPIC0="0x701dc46bd5b2c585b3fc6007e2d6d90d11df820d156491dd6f480c96440233cc"

is_truthy() {
  case "$1" in
    true|TRUE|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

log() {
  echo "[demo-sepolia] $*"
}

cleanup() {
  disable_receiver_reporter_after_demo
  if [[ -n "${CRE_RUNTIME_ENV_FILE}" && -f "${CRE_RUNTIME_ENV_FILE}" ]]; then
    rm -f "${CRE_RUNTIME_ENV_FILE}" || true
  fi
}

trap cleanup EXIT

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

append_env_var_if_set() {
  local file="$1"
  local key="$2"
  local value="${!key:-}"

  if [[ -n "${value}" ]]; then
    upsert_env_var "${file}" "${key}" "${value}"
  fi
}

read_receiver_reporter_allowlist_status() {
  local status
  status="$(
    cast call \
      "${ORACLE_REGISTRY_ADDRESS}" \
      "isReporter(address)(bool)" \
      "${ORACLE_REGISTRY_RECEIVER}" \
      --rpc-url "${TESTNET_RPC_URL}" 2>/dev/null || true
  )"
  echo "${status}" | tr -d '\n[:space:]'
}

enable_receiver_reporter_for_demo() {
  if ! is_truthy "${DEMO_TEMP_ALLOWLIST_RECEIVER_REPORTER}"; then
    return 0
  fi

  if [[ -z "${ORACLE_REGISTRY_ADDRESS:-}" || -z "${ORACLE_REGISTRY_RECEIVER:-}" ]]; then
    echo "Missing ORACLE_REGISTRY_ADDRESS or ORACLE_REGISTRY_RECEIVER in ${HANDOFF_FILE}." >&2
    exit 1
  fi

  local current_status
  current_status="$(read_receiver_reporter_allowlist_status)"
  if [[ "${current_status}" == "true" ]]; then
    log "Receiver reporter already allowlisted; skipping temporary allowlist enable."
    return 0
  fi
  if [[ "${current_status}" != "false" ]]; then
    echo "Failed to read receiver reporter allowlist status before demo run." >&2
    exit 1
  fi

  local owner_key="${ORACLE_REGISTRY_OWNER_PRIVATE_KEY:-${TESTNET_PRIVATE_KEY:-}}"
  if [[ -z "${owner_key}" ]]; then
    echo "Missing owner key for temporary reporter allowlist." >&2
    echo "Set ORACLE_REGISTRY_OWNER_PRIVATE_KEY (or TESTNET_PRIVATE_KEY if deployer is owner)." >&2
    exit 1
  fi

  log "Temporarily allowlisting receiver as reporter for Sepolia demo run."
  local send_output
  if ! send_output="$(
    cast send "${ORACLE_REGISTRY_ADDRESS}" "setReporter(address,bool)" "${ORACLE_REGISTRY_RECEIVER}" true \
      --rpc-url "${TESTNET_RPC_URL}" \
      --private-key "${owner_key}" 2>&1
  )"; then
    echo "Temporary reporter allowlist enable transaction failed." >&2
    echo "${send_output}" >&2
    exit 1
  fi

  current_status="$(read_receiver_reporter_allowlist_status)"
  if [[ "${current_status}" != "true" ]]; then
    echo "Temporary reporter allowlist enable did not take effect." >&2
    exit 1
  fi

  DEMO_RECEIVER_REPORTER_TEMP_ENABLED="true"
  DEMO_RECEIVER_REPORTER_OWNER_PRIVATE_KEY="${owner_key}"
  DEMO_RECEIVER_REPORTER_ENABLE_TX_HASH="$(echo "${send_output}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
  if [[ -z "${DEMO_RECEIVER_REPORTER_ENABLE_TX_HASH}" ]]; then
    log "Could not parse temporary reporter allowlist enable tx hash."
  fi
}

disable_receiver_reporter_after_demo() {
  if [[ "${DEMO_RECEIVER_REPORTER_TEMP_ENABLED}" != "true" ]]; then
    return 0
  fi

  if [[ -z "${ORACLE_REGISTRY_ADDRESS:-}" || -z "${ORACLE_REGISTRY_RECEIVER:-}" || -z "${TESTNET_RPC_URL:-}" ]]; then
    log "Skipping receiver reporter rollback: missing registry/receiver/rpc context."
    return 0
  fi

  if [[ -z "${DEMO_RECEIVER_REPORTER_OWNER_PRIVATE_KEY:-}" ]]; then
    log "Skipping receiver reporter rollback: missing owner private key."
    return 0
  fi

  log "Reverting temporary receiver reporter allowlist after demo run."
  local send_output
  if ! send_output="$(
    cast send "${ORACLE_REGISTRY_ADDRESS}" "setReporter(address,bool)" "${ORACLE_REGISTRY_RECEIVER}" false \
      --rpc-url "${TESTNET_RPC_URL}" \
      --private-key "${DEMO_RECEIVER_REPORTER_OWNER_PRIVATE_KEY}" 2>&1
  )"; then
    log "Receiver reporter rollback transaction failed; manual rollback may be required."
    log "${send_output}"
    return 0
  fi
  DEMO_RECEIVER_REPORTER_DISABLE_TX_HASH="$(echo "${send_output}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
  DEMO_RECEIVER_REPORTER_TEMP_ENABLED="false"
}

apply_github_notifications_config() {
  local config_file="$1"
  local env_file="${2:-}"

  node - "$config_file" "$env_file" <<'NODE'
const fs = require('fs')
const [configPath, envPath] = process.argv.slice(2)

const toBool = (value) => {
  if (typeof value !== 'string') return undefined
  const normalized = value.trim().toLowerCase()
  if (['1', 'true', 'yes', 'on'].includes(normalized)) return true
  if (['0', 'false', 'no', 'off'].includes(normalized)) return false
  return undefined
}

const parseCsv = (value) => {
  if (!value) return undefined
  const items = value.split(',').map((v) => v.trim()).filter(Boolean)
  return items.length > 0 ? items : undefined
}

const stripTokenField = (value) => {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return value
  const { token: _token, ...rest } = value
  return rest
}

const parseDotEnv = (filePath) => {
  const values = {}
  if (!filePath || !fs.existsSync(filePath)) return values
  const text = fs.readFileSync(filePath, 'utf8')
  for (const rawLine of text.split(/\r?\n/)) {
    const line = rawLine.trim()
    if (!line || line.startsWith('#')) continue
    const match = /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/.exec(line)
    if (!match) continue
    let value = match[2].trim()
    if (
      (value.startsWith('"') && value.endsWith('"')) ||
      (value.startsWith("'") && value.endsWith("'"))
    ) {
      value = value.slice(1, -1)
    }
    values[match[1]] = value
  }
  return values
}

const envFromFile = parseDotEnv(envPath)
const readVar = (key) => process.env[key] ?? envFromFile[key]

const repo = readVar('ORACLE_HYGIENE_GITHUB_REPO')
const enabled = toBool(readVar('ORACLE_HYGIENE_GITHUB_ENABLED'))
const routesRaw = readVar('ORACLE_HYGIENE_GITHUB_ROUTES_JSON')
const tokenSecretId = readVar('ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID')
const tokenSecretNamespace = readVar('ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE')

if (!repo && !routesRaw && enabled !== true) {
  process.exit(0)
}

const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
const existingGitHubRaw =
  config.notifications && typeof config.notifications === 'object' ? config.notifications.github || {} : {}
const existingGitHub = stripTokenField(existingGitHubRaw)
const existingRoutes = Array.isArray(existingGitHubRaw.routes)
  ? existingGitHubRaw.routes.map(stripTokenField)
  : undefined
const github = {
  ...existingGitHub,
  ...(existingRoutes ? { routes: existingRoutes } : {}),
  ...(enabled !== undefined ? { enabled } : {}),
  ...(repo ? { repository: repo } : {}),
  ...(parseCsv(readVar('ORACLE_HYGIENE_GITHUB_LABELS'))
    ? { labels: parseCsv(readVar('ORACLE_HYGIENE_GITHUB_LABELS')) }
    : {}),
  ...(readVar('ORACLE_HYGIENE_GITHUB_ASSIGNEE')
    ? { assignee: readVar('ORACLE_HYGIENE_GITHUB_ASSIGNEE') }
    : {}),
  ...(toBool(readVar('ORACLE_HYGIENE_GITHUB_COMMENT_ON_REPEAT')) !== undefined
    ? { commentOnRepeat: toBool(readVar('ORACLE_HYGIENE_GITHUB_COMMENT_ON_REPEAT')) }
    : {}),
  ...(readVar('ORACLE_HYGIENE_GITHUB_ISSUE_TITLE_PREFIX')
    ? { issueTitlePrefix: readVar('ORACLE_HYGIENE_GITHUB_ISSUE_TITLE_PREFIX') }
    : {}),
  ...(tokenSecretId ? { tokenSecretId } : {}),
  ...(tokenSecretNamespace ? { tokenSecretNamespace } : {}),
}

if (routesRaw) {
  try {
    const parsed = JSON.parse(routesRaw)
    if (Array.isArray(parsed)) {
      github.routes = parsed.map(stripTokenField)
    }
  } catch {
    // ignore invalid route JSON
  }
}

if (!config.notifications || typeof config.notifications !== 'object') {
  config.notifications = {}
}
config.notifications.github = github

fs.writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`)
NODE
}

apply_feed_status_config() {
  local config_file="$1"
  local deprecation_overrides_enabled="$2"

  node - "$config_file" "$deprecation_overrides_enabled" <<'NODE'
const fs = require('fs')
const [configPath, rawEnabled] = process.argv.slice(2)

const normalized = String(rawEnabled || '').trim().toLowerCase()
const enabled = ['1', 'true', 'yes', 'on'].includes(normalized)

const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
if (!config.feedStatus || typeof config.feedStatus !== 'object') {
  config.feedStatus = {}
}
config.feedStatus.demoDeprecationOverridesEnabled = enabled

fs.writeFileSync(configPath, `${JSON.stringify(config, null, 2)}\n`)
NODE
}

extract_non_compliant_tx_hash() {
  local file="$1"
  local hash
  hash="$(
    grep 'Submitted finding .*status=NON_COMPLIANT' "${file}" \
      | sed -nE 's/.*txHash=(0x[0-9a-fA-F]{64}).*/\1/p' \
      | tail -n 1 || true
  )"
  if [[ -n "${hash}" ]]; then
    echo "${hash}"
    return 0
  fi

  # Fallback parser: extract tx hash from structured workflow result payloads.
  node - "${file}" <<'NODE'
const fs = require('fs')

const filePath = process.argv[2]
const text = fs.readFileSync(filePath, 'utf8')
const lines = text.split(/\r?\n/)

const tryParseJsonObject = (raw) => {
  const trimmed = String(raw || '').trim()
  if (!trimmed) {
    return null
  }

  const attempts = [trimmed]
  if (
    (trimmed.startsWith('"') && trimmed.endsWith('"')) ||
    (trimmed.startsWith("'") && trimmed.endsWith("'"))
  ) {
    attempts.push(trimmed.slice(1, -1))
  }

  for (const attempt of attempts) {
    try {
      let parsed = JSON.parse(attempt)
      if (typeof parsed === 'string') {
        parsed = JSON.parse(parsed)
      }
      if (parsed && typeof parsed === 'object') {
        return parsed
      }
    } catch {
      // best effort across line formats
    }
  }

  return null
}

const candidates = []
for (let i = 0; i < lines.length; i += 1) {
  const line = lines[i]
  if (!line.includes('Workflow Simulation Result')) {
    continue
  }

  const split = line.split('Workflow Simulation Result:')
  if (split.length > 1 && split[1].trim().length > 0) {
    candidates.push(split[1])
  }

  for (let j = i + 1; j < Math.min(lines.length, i + 8); j += 1) {
    if (lines[j].trim().length > 0) {
      candidates.push(lines[j])
    }
  }
}

for (const candidate of candidates) {
  const parsed = tryParseJsonObject(candidate)
  if (!parsed || !Array.isArray(parsed.targetStats)) {
    continue
  }

  const hashes = []
  for (const stats of parsed.targetStats) {
    const nonCompliantFeeds = Number(stats?.nonCompliantFeeds || 0)
    const submittedTxHashes = Array.isArray(stats?.submittedTxHashes) ? stats.submittedTxHashes : []
    if (nonCompliantFeeds > 0) {
      for (const txHash of submittedTxHashes) {
        if (typeof txHash === 'string' && /^0x[0-9a-fA-F]{64}$/.test(txHash)) {
          hashes.push(txHash)
        }
      }
    }
  }

  if (hashes.length > 0) {
    process.stdout.write(hashes[hashes.length - 1])
    process.exit(0)
  }
}

process.exit(1)
NODE
}

has_non_compliant_finding() {
  local file="$1"
  if grep -q 'feedClassification .*status=NON_COMPLIANT' "${file}"; then
    return 0
  fi
  if grep -q 'statusSummary .*nonCompliant=[1-9][0-9]*' "${file}"; then
    return 0
  fi
  return 1
}

extract_oracle_status_updated_event_index() {
  local tx_hash="$1"
  local rpc_url="$2"
  local topic0="$3"
  local receipt_payload=""
  local attempt=0

  for attempt in $(seq 1 30); do
    receipt_payload="$(cast rpc --rpc-url "${rpc_url}" eth_getTransactionReceipt "${tx_hash}" 2>/dev/null || true)"
    if [[ -n "${receipt_payload}" ]] && [[ "${receipt_payload}" != "null" ]]; then
      break
    fi
    sleep 1
  done

  if [[ -z "${receipt_payload}" ]]; then
    return 1
  fi

  node - "${topic0}" "${receipt_payload}" <<'NODE'
const [topic0, rawArg] = process.argv.slice(2)
const raw = (rawArg || '').trim()
if (!raw) {
  process.exit(1)
}

const payload = JSON.parse(raw)
const receipt = payload && typeof payload === 'object' && payload.result ? payload.result : payload
if (!receipt || receipt === 'null') {
  process.exit(1)
}

const logs = Array.isArray(receipt.logs) ? receipt.logs : []
const index = logs.findIndex((entry) => {
  const entryTopics = Array.isArray(entry?.topics) ? entry.topics : []
  const firstTopic = typeof entryTopics[0] === 'string' ? entryTopics[0] : ''
  return firstTopic.toLowerCase() === topic0.toLowerCase()
})

if (index < 0) {
  process.exit(1)
}

process.stdout.write(String(index))
NODE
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

  CRE_RUNTIME_ENV_FILE="$(mktemp /tmp/oracle-hygiene-sepolia-cre-env.XXXXXX)"
  cp "$CRE_ENV_FILE" "$CRE_RUNTIME_ENV_FILE"
  upsert_env_var "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED" "$DEMO_DEPRECATION_OVERRIDES_ENABLED"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_ENABLED"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_REPO"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_TOKEN"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_LABELS"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_ASSIGNEE"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_COMMENT_ON_REPEAT"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_ISSUE_TITLE_PREFIX"
  append_env_var_if_set "$CRE_RUNTIME_ENV_FILE" "GITHUB_TOKEN"

  # Ensure workflow code that reads process.env can resolve GitHub notifier settings.
  # shellcheck disable=SC1090
  set -a
  source "$CRE_RUNTIME_ENV_FILE"
  set +a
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
  log "Emergency override enabled: setting target #2 verifyFeeds=false."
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
apply_github_notifications_config "$CONFIG_FILE" "${CRE_RUNTIME_ENV_FILE:-${CRE_ENV_FILE}}"
apply_feed_status_config "$CONFIG_FILE" "$DEMO_DEPRECATION_OVERRIDES_ENABLED"

if [[ ! -f "$HANDOFF_FILE" ]]; then
  echo "HANDOFF_FILE not found: ${HANDOFF_FILE}" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$HANDOFF_FILE"

CRE_SMOKE_TX_HASH=""
INCIDENT_TRIGGER_EXECUTED="false"
INCIDENT_TRIGGER_TX_HASH=""
INCIDENT_TRIGGER_EVENT_INDEX=""
INCIDENT_TRIGGER_RESULT=""
if is_truthy "$DEMO_RUN_CRE"; then
  enable_receiver_reporter_for_demo

  cre -R "${ROOT_DIR}/cre" -e "${CRE_RUNTIME_ENV_FILE}" -T production-settings workflow simulate ./oracle-hygiene-scan \
    --broadcast \
    --non-interactive \
    --trigger-index 0 | tee "$CRE_LOG_FILE"

  CRE_SMOKE_TX_HASH="$(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "$CRE_LOG_FILE" | sed 's/txHash=//' | tail -n 1 || true)"
  if [[ -n "$CRE_SMOKE_TX_HASH" && -f "$HANDOFF_FILE" ]]; then
    upsert_env_var "$HANDOFF_FILE" "CRE_SMOKE_TX_HASH" "$CRE_SMOKE_TX_HASH"
    upsert_env_var "$HANDOFF_FILE" "CRE_SMOKE_TX_URL" "${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
  fi

  if is_truthy "$DEMO_RUN_INCIDENT_TRIGGER"; then
    INCIDENT_TRIGGER_TX_HASH="$(extract_non_compliant_tx_hash "$CRE_LOG_FILE" || true)"
    if [[ -z "${INCIDENT_TRIGGER_TX_HASH}" ]]; then
      if ! has_non_compliant_finding "$CRE_LOG_FILE"; then
        log "No NON_COMPLIANT findings were produced in phase-1; skipping incident trigger replay."
        INCIDENT_TRIGGER_RESULT="skipped:no_non_compliant_findings"
      else
        echo "Failed to locate NON_COMPLIANT submission tx hash for incident trigger replay." >&2
        exit 1
      fi
    else
      INCIDENT_TRIGGER_EVENT_INDEX="$(
        extract_oracle_status_updated_event_index \
          "${INCIDENT_TRIGGER_TX_HASH}" \
          "${TESTNET_RPC_URL}" \
          "${ORACLE_STATUS_UPDATED_TOPIC0}" || true
      )"
      if [[ -z "${INCIDENT_TRIGGER_EVENT_INDEX}" ]]; then
        echo "Failed to locate OracleStatusUpdated event index in tx ${INCIDENT_TRIGGER_TX_HASH}." >&2
        exit 1
      fi

      log "Running CRE workflow incident trigger for tx=${INCIDENT_TRIGGER_TX_HASH} eventIndex=${INCIDENT_TRIGGER_EVENT_INDEX}."
      cre -R "${ROOT_DIR}/cre" -e "${CRE_RUNTIME_ENV_FILE}" -T production-settings workflow simulate ./oracle-hygiene-scan \
        --non-interactive \
        --trigger-index 1 \
        --evm-tx-hash "${INCIDENT_TRIGGER_TX_HASH}" \
        --evm-event-index "${INCIDENT_TRIGGER_EVENT_INDEX}" | tee "$INCIDENT_TRIGGER_LOG_FILE"

      INCIDENT_TRIGGER_EXECUTED="true"
      INCIDENT_TRIGGER_RESULT="$(grep 'nonCompliantIncident result' "$INCIDENT_TRIGGER_LOG_FILE" | tail -n 1 || true)"
    fi
  fi

  disable_receiver_reporter_after_demo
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
if [[ -n "${DEMO_RECEIVER_REPORTER_ENABLE_TX_HASH}" ]]; then
  echo "RECEIVER_REPORTER_TEMP_ENABLE_TX_HASH=${DEMO_RECEIVER_REPORTER_ENABLE_TX_HASH}"
fi
if [[ -n "${DEMO_RECEIVER_REPORTER_DISABLE_TX_HASH}" ]]; then
  echo "RECEIVER_REPORTER_TEMP_DISABLE_TX_HASH=${DEMO_RECEIVER_REPORTER_DISABLE_TX_HASH}"
fi
if is_truthy "$DEMO_RUN_INCIDENT_TRIGGER"; then
  echo "INCIDENT_TRIGGER_EXECUTED=${INCIDENT_TRIGGER_EXECUTED}"
  echo "INCIDENT_TRIGGER_TX_HASH=${INCIDENT_TRIGGER_TX_HASH}"
  echo "INCIDENT_TRIGGER_EVENT_INDEX=${INCIDENT_TRIGGER_EVENT_INDEX}"
  if [[ -n "${INCIDENT_TRIGGER_RESULT}" ]]; then
    echo "INCIDENT_TRIGGER_RESULT=${INCIDENT_TRIGGER_RESULT}"
  fi
fi
echo "DASHBOARD_URL=${DASHBOARD_URL}"
echo "NEXT_STEPS=Open DASHBOARD_SHARE_LINK_A or DASHBOARD_SHARE_LINK_B and click Load reports"
