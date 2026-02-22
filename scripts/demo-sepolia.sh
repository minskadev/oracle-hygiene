#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-${ROOT_DIR}/.env}"
HANDOFF_FILE="${HANDOFF_FILE:-${ROOT_DIR}/deployments/sepolia-handoff.env}"
TARGETS_FILE="${TARGETS_FILE:-${ROOT_DIR}/deployments/sepolia-demo-targets.env}"
CONFIG_FILE="${CONFIG_FILE:-${ROOT_DIR}/cre/oracle-hygiene-scan/config.production.json}"
HEARTBEAT_FIXTURE="${HEARTBEAT_FIXTURE:-${ROOT_DIR}/cre/data/feeds/heartbeats/11155111.json}"
CRE_ENV_FILE="${CRE_ENV_FILE:-${ROOT_DIR}/cre/.env}"
CRE_RUNTIME_ENV_FILE=""
CRE_LOG_FILE="${CRE_LOG_FILE:-/tmp/oracle-hygiene-sepolia-demo.log}"
CRE_LOG_FILE_AFTER="${CRE_LOG_FILE_AFTER:-/tmp/oracle-hygiene-sepolia-demo-after.log}"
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
DEMO_RUN_REMEDIATION_REPLAY="${DEMO_RUN_REMEDIATION_REPLAY:-true}"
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

dashboard_next_bin_exists() {
  [[ -x "${DASHBOARD_DIR}/node_modules/.bin/next" ]]
}

ensure_dashboard_dependencies() {
  if dashboard_next_bin_exists; then
    return 0
  fi

  log "Installing dashboard dependencies in ${DASHBOARD_DIR}."
  (cd "${DASHBOARD_DIR}" && bun install)

  if ! dashboard_next_bin_exists; then
    echo "Dashboard dependency install finished, but next binary is still missing at ${DASHBOARD_DIR}/node_modules/.bin/next." >&2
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

load_env_file_defaults() {
  local file="$1"
  if [[ ! -f "${file}" ]]; then
    return 0
  fi

  local -A preserved_values=()
  local -A seen_keys=()
  local raw_line key
  while IFS= read -r raw_line; do
    if [[ "${raw_line}" =~ ^[[:space:]]*# ]]; then
      continue
    fi
    if [[ "${raw_line}" =~ ^[[:space:]]*(export[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*)= ]]; then
      key="${BASH_REMATCH[2]}"
      if [[ -n "${seen_keys[${key}]:-}" ]]; then
        continue
      fi
      seen_keys["${key}"]=1
      if [[ -n "${!key:-}" ]]; then
        preserved_values["${key}"]="${!key}"
      fi
    fi
  done < "${file}"

  local source_file="${file}"
  local normalized_tmp=""
  if grep -q $'\r' "${file}" 2>/dev/null; then
    normalized_tmp="$(mktemp /tmp/oracle-hygiene-env.XXXXXX)"
    tr -d '\r' < "${file}" > "${normalized_tmp}"
    source_file="${normalized_tmp}"
  fi

  # shellcheck disable=SC1090
  set -a
  source "${source_file}"
  set +a

  if [[ -n "${normalized_tmp}" ]]; then
    rm -f "${normalized_tmp}" || true
  fi

  for key in "${!preserved_values[@]}"; do
    export "${key}=${preserved_values[${key}]}"
  done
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

normalize_uint() {
  local value
  value="$(echo "$1" | tr -d '[:space:]')"
  if [[ "$value" =~ ^0x[0-9a-fA-F]+$ ]]; then
    printf '%d' "$((value))"
    return 0
  fi
  if [[ "$value" =~ ^[0-9]+$ ]]; then
    printf '%s' "$value"
    return 0
  fi
  return 1
}

extract_status_summary_value() {
  local file="$1"
  local key="$2"
  local from_json
  from_json="$(extract_workflow_result_json_value "${file}" status "${key}" || true)"
  if [[ -n "${from_json}" ]]; then
    echo "${from_json}"
    return 0
  fi

  local summary_line
  summary_line="$(grep 'statusSummary ' "${file}" | tail -n 1 || true)"
  if [[ -z "${summary_line}" ]]; then
    return 1
  fi

  echo "${summary_line}" | sed -nE "s/.*${key}=([0-9]+).*/\1/p"
}

extract_protocol_code_count() {
  local file="$1"
  local protocol_address="$2"
  local code="$3"
  grep -c "feedClassification protocolAddress=${protocol_address} .* code=${code} " "${file}" || true
}

extract_target_summary_value() {
  local file="$1"
  local target_index="$2"
  local key="$3"
  local from_json
  from_json="$(extract_workflow_result_json_value "${file}" target "${key}" "${target_index}" || true)"
  if [[ -n "${from_json}" ]]; then
    echo "${from_json}"
    return 0
  fi

  local target_line
  target_line="$(grep "targetIndex=${target_index} " "${file}" | tail -n 1 || true)"
  if [[ -z "${target_line}" ]]; then
    return 1
  fi

  echo "${target_line}" | sed -nE "s/.*${key}=([0-9]+).*/\1/p"
}

extract_workflow_result_json_value() {
  local file="$1"
  local selector="$2"
  local key="$3"
  local target_index="${4:-}"
  node - "${file}" "${selector}" "${key}" "${target_index}" <<'NODE'
const fs = require('fs')

const [filePath, selector, key, targetIndexRaw] = process.argv.slice(2)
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
      // best-effort parse across candidate formats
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

let parsed = null
for (const candidate of candidates) {
  parsed = tryParseJsonObject(candidate)
  if (parsed) {
    break
  }
}

if (!parsed) {
  process.exit(1)
}

const asIntString = (value) => {
  const numeric = Number(value)
  if (!Number.isFinite(numeric)) {
    return null
  }
  return String(Math.trunc(numeric))
}

if (selector === 'status') {
  const compliant = Number(parsed.compliantCount)
  const discovered = Number(parsed.discoveredCandidates)
  const nonCompliant = Array.isArray(parsed.targetStats)
    ? parsed.targetStats.reduce((sum, entry) => sum + Number(entry?.nonCompliantFeeds || 0), 0)
    : Number(parsed.nonCompliantCount)

  const metrics = {
    compliant,
    nonCompliant,
    discovered,
  }

  const value = asIntString(metrics[key])
  if (value === null) {
    process.exit(1)
  }
  process.stdout.write(value)
  process.exit(0)
}

if (selector === 'target') {
  const targetIndex = Number(targetIndexRaw)
  if (!Number.isInteger(targetIndex) || targetIndex < 0) {
    process.exit(1)
  }
  if (!Array.isArray(parsed.targetStats) || targetIndex >= parsed.targetStats.length) {
    process.exit(1)
  }

  const entry = parsed.targetStats[targetIndex] || {}
  const metrics = {
    discoveredCandidates: Number(entry.discoveredCandidates),
    verifiedFeeds: Number(entry.verifiedFeeds),
    skippedNonFeeds: Number(entry.skippedNonFeeds),
    compliant: Number(entry.compliantFeeds),
    unknown: Number(entry.unknownFeeds),
    nonCompliant: Number(entry.nonCompliantFeeds),
    skippedDuplicateReports: Number(entry.skippedDuplicateReports),
    submitted: Array.isArray(entry.submittedTxHashes) ? entry.submittedTxHashes.length : Number.NaN,
  }

  const value = asIntString(metrics[key])
  if (value === null) {
    process.exit(1)
  }
  process.stdout.write(value)
  process.exit(0)
}

process.exit(1)
NODE
}

update_sepolia_heartbeat_fixture() {
  local fixture_file="$1"
  local stale_feed="$2"
  local healthy_feed="$3"
  local heartbeat_seconds="$4"

  node - "${fixture_file}" "${stale_feed}" "${healthy_feed}" "${heartbeat_seconds}" <<'NODE'
const fs = require('fs')

const [fixturePath, staleFeed, healthyFeed, heartbeatRaw] = process.argv.slice(2)
const heartbeatSeconds = Number(heartbeatRaw)
if (!Number.isInteger(heartbeatSeconds) || heartbeatSeconds <= 0) {
  throw new Error(`Invalid heartbeatSeconds: ${heartbeatRaw}`)
}

const normalizeAddress = (value) => String(value || '').trim().toLowerCase()
const stale = normalizeAddress(staleFeed)
const healthy = normalizeAddress(healthyFeed)
if (!/^0x[0-9a-f]{40}$/.test(stale) || !/^0x[0-9a-f]{40}$/.test(healthy)) {
  throw new Error('Invalid stale/healthy feed address')
}

let parsed = { heartbeats: [] }
if (fs.existsSync(fixturePath)) {
  const raw = fs.readFileSync(fixturePath, 'utf8')
  const json = JSON.parse(raw)
  if (json && typeof json === 'object' && Array.isArray(json.heartbeats)) {
    parsed = json
  }
}

const byAddress = new Map()
for (const entry of parsed.heartbeats) {
  const address = normalizeAddress(entry?.address)
  const existingHeartbeat = Number(entry?.heartbeatSeconds)
  if (!/^0x[0-9a-f]{40}$/.test(address) || !Number.isInteger(existingHeartbeat) || existingHeartbeat <= 0) {
    continue
  }
  byAddress.set(address, {
    address,
    heartbeatSeconds: existingHeartbeat,
  })
}

byAddress.set(stale, { address: stale, heartbeatSeconds })
byAddress.set(healthy, { address: healthy, heartbeatSeconds })

const output = {
  heartbeats: Array.from(byAddress.values()),
}

fs.writeFileSync(fixturePath, `${JSON.stringify(output, null, 2)}\n`)
NODE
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
  local fallback_env_file="${3:-}"

  node - "$config_file" "$env_file" "$fallback_env_file" <<'NODE'
const fs = require('fs')
const [configPath, envPath, fallbackEnvPath] = process.argv.slice(2)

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

const stripGitHubAuthFields = (value) => {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return value
  const { token: _token, tokenSecretId: _tokenSecretId, tokenSecretNamespace: _tokenSecretNamespace, ...rest } = value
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
const envFromFallbackFile = parseDotEnv(fallbackEnvPath)
const readVar = (key) => process.env[key] ?? envFromFile[key] ?? envFromFallbackFile[key]

const repo = readVar('ORACLE_HYGIENE_GITHUB_REPO')
const enabled = toBool(readVar('ORACLE_HYGIENE_GITHUB_ENABLED'))
const routesRaw = readVar('ORACLE_HYGIENE_GITHUB_ROUTES_JSON')
if (!repo && !routesRaw && enabled !== true) {
  process.exit(0)
}

const config = JSON.parse(fs.readFileSync(configPath, 'utf8'))
const existingGitHubRaw =
  config.notifications && typeof config.notifications === 'object' ? config.notifications.github || {} : {}
const existingGitHub = stripGitHubAuthFields(existingGitHubRaw)
const existingRoutes = Array.isArray(existingGitHubRaw.routes)
  ? existingGitHubRaw.routes.map(stripGitHubAuthFields)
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
}

if (routesRaw) {
  try {
    const parsed = JSON.parse(routesRaw)
    if (Array.isArray(parsed)) {
      github.routes = parsed.map(stripGitHubAuthFields)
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

extract_workflow_result_metric() {
  local file="$1"
  local metric="$2"
  node - "$file" "$metric" <<'NODE'
const fs = require('fs')

const [filePath, metric] = process.argv.slice(2)
const text = fs.readFileSync(filePath, 'utf8')
const lines = text.split(/\r?\n/)

const tryParseJsonObject = (raw) => {
  const trimmed = raw.trim()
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
      // best-effort parse across candidate formats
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

let parsed = null
for (const candidate of candidates) {
  parsed = tryParseJsonObject(candidate)
  if (parsed) {
    break
  }
}

if (!parsed) {
  process.exit(1)
}

const compliant = Number(parsed.compliantCount)
const discovered = Number(parsed.discoveredCandidates)
const nonCompliant = Array.isArray(parsed.targetStats)
  ? parsed.targetStats.reduce((sum, entry) => sum + Number(entry?.nonCompliantFeeds || 0), 0)
  : Number(parsed.nonCompliantCount)

const metrics = {
  compliant,
  nonCompliant,
  discovered,
}

const value = metrics[metric]
if (!Number.isFinite(value)) {
  process.exit(1)
}

process.stdout.write(String(Math.trunc(value)))
NODE
}

require_cmd node
require_cmd cast
require_cmd forge
require_cmd cre
if is_truthy "$DEMO_START_DASHBOARD"; then
  require_cmd bun
fi

load_env_file_defaults "$ENV_FILE"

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
  if [[ -z "${ORACLE_HYGIENE_GITHUB_TOKEN:-}" && -n "${GITHUB_TOKEN:-}" ]]; then
    upsert_env_var "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_TOKEN" "$GITHUB_TOKEN"
  fi
  if [[ -z "${ORACLE_HYGIENE_GITHUB_TOKEN:-}" && -z "${GITHUB_TOKEN:-}" ]]; then
    # CRE resolves secrets before runtime; keep demo execution runnable without requiring a real GitHub token.
    upsert_env_var "$CRE_RUNTIME_ENV_FILE" "ORACLE_HYGIENE_GITHUB_TOKEN" "demo-placeholder-token"
  fi

  CRE_RUNTIME_ENV_SOURCE_FILE="$CRE_RUNTIME_ENV_FILE"
  CRE_RUNTIME_ENV_NORMALIZED_TMP=""
  if grep -q $'\r' "$CRE_RUNTIME_ENV_FILE" 2>/dev/null; then
    CRE_RUNTIME_ENV_NORMALIZED_TMP="$(mktemp /tmp/oracle-hygiene-cre-env-source.XXXXXX)"
    tr -d '\r' < "$CRE_RUNTIME_ENV_FILE" > "$CRE_RUNTIME_ENV_NORMALIZED_TMP"
    CRE_RUNTIME_ENV_SOURCE_FILE="$CRE_RUNTIME_ENV_NORMALIZED_TMP"
  fi

  # Ensure workflow code that reads process.env can resolve GitHub notifier settings.
  # shellcheck disable=SC1090
  set -a
  source "$CRE_RUNTIME_ENV_SOURCE_FILE"
  set +a

  if [[ -n "${CRE_RUNTIME_ENV_NORMALIZED_TMP}" ]]; then
    rm -f "$CRE_RUNTIME_ENV_NORMALIZED_TMP" || true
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
SEPOLIA_PROTOCOL_ADAPTERS="${SEPOLIA_PROTOCOL_ADAPTERS:-}"
SEPOLIA_HEALTHY_HEARTBEAT_FEED="${DEMO_SEPOLIA_HEALTHY_HEARTBEAT_FEED:-${DEMO_SEPOLIA_COMPLIANT_FEED:-}}"
SEPOLIA_STALE_HEARTBEAT_FEED="${DEMO_SEPOLIA_STALE_HEARTBEAT_FEED:-${DEMO_SEPOLIA_MIXED_NON_COMPLIANT_FEED:-${DEMO_SEPOLIA_NON_COMPLIANT_FEED:-}}}"
SEPOLIA_TARGET2_NON_COMPLIANT_FEED="${DEMO_SEPOLIA_NON_COMPLIANT_FEED:-${SEPOLIA_STALE_HEARTBEAT_FEED:-}}"
SEPOLIA_HEARTBEAT_SECONDS="${DEMO_SEPOLIA_HEARTBEAT_SECONDS:-3600}"
SEPOLIA_FEEDS_MUTABLE="${DEMO_SEPOLIA_FEEDS_MUTABLE:-false}"

if [[ ! "${SEPOLIA_HEARTBEAT_SECONDS}" =~ ^[0-9]+$ || "${SEPOLIA_HEARTBEAT_SECONDS}" -le 0 ]]; then
  echo "DEMO_SEPOLIA_HEARTBEAT_SECONDS must be a positive integer in ${TARGETS_FILE}." >&2
  exit 1
fi
if [[ ! "${SEPOLIA_HEALTHY_HEARTBEAT_FEED}" =~ ^0x[0-9a-fA-F]{40}$ || ! "${SEPOLIA_STALE_HEARTBEAT_FEED}" =~ ^0x[0-9a-fA-F]{40}$ || ! "${SEPOLIA_TARGET2_NON_COMPLIANT_FEED}" =~ ^0x[0-9a-fA-F]{40}$ ]]; then
  echo "Missing valid heartbeat feed addresses in ${TARGETS_FILE}." >&2
  exit 1
fi

log "Updating Sepolia heartbeat fixture ${HEARTBEAT_FIXTURE} with stale=${SEPOLIA_STALE_HEARTBEAT_FEED} healthy=${SEPOLIA_HEALTHY_HEARTBEAT_FEED} heartbeatSeconds=${SEPOLIA_HEARTBEAT_SECONDS}."
update_sepolia_heartbeat_fixture "${HEARTBEAT_FIXTURE}" "${SEPOLIA_STALE_HEARTBEAT_FEED}" "${SEPOLIA_HEALTHY_HEARTBEAT_FEED}" "${SEPOLIA_HEARTBEAT_SECONDS}"

SEPOLIA_PROTOCOL_TARGETS="$SEPOLIA_PROTOCOL_TARGETS" \
SEPOLIA_PROTOCOL_ADAPTERS="$SEPOLIA_PROTOCOL_ADAPTERS" \
  "${ROOT_DIR}/scripts/update-production-config-from-handoff.sh"
SEPOLIA_TARGET2_PROTOCOL="$(echo "${SEPOLIA_PROTOCOL_TARGETS}" | cut -d',' -f2 | tr -d '[:space:]')"
if [[ ! "${SEPOLIA_TARGET2_PROTOCOL}" =~ ^0x[0-9a-fA-F]{40}$ ]]; then
  echo "Failed to resolve target #2 protocol from SEPOLIA_PROTOCOL_TARGETS." >&2
  exit 1
fi

apply_github_notifications_config "$CONFIG_FILE" "${CRE_RUNTIME_ENV_FILE:-${CRE_ENV_FILE}}" "${ROOT_DIR}/cre/.env"
apply_feed_status_config "$CONFIG_FILE" "$DEMO_DEPRECATION_OVERRIDES_ENABLED"

if [[ ! -f "$HANDOFF_FILE" ]]; then
  echo "HANDOFF_FILE not found: ${HANDOFF_FILE}" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$HANDOFF_FILE"

CRE_SMOKE_TX_HASH=""
TX_HASHES=()
TX_HASHES_PHASE1=()
TX_HASHES_PHASE2=()
HEARTBEAT_OK_COUNT=""
HEARTBEAT_EXCEEDED_COUNT=""
HEARTBEAT_SOURCE_COUNT=""
PHASE1_COMPLIANT_COUNT=""
PHASE1_NON_COMPLIANT_COUNT=""
PHASE1_TARGET2_NON_COMPLIANT_COUNT=""
PHASE1_TARGET2_DEPRECATED_COUNT=""
REMEDIATION_TX_HASH=""
PHASE2_COMPLIANT_COUNT=""
PHASE2_NON_COMPLIANT_COUNT=""
PHASE2_TARGET2_NON_COMPLIANT_COUNT=""
PHASE2_TARGET2_DEPRECATED_COUNT=""
HEARTBEAT_OK_COUNT_AFTER=""
HEARTBEAT_EXCEEDED_COUNT_AFTER=""
HEALTHY_FEED_SYNC_TX_HASH=""
STALE_FEED_PRIME_TX_HASH=""
INCIDENT_TRIGGER_EXECUTED="false"
INCIDENT_TRIGGER_TX_HASH=""
INCIDENT_TRIGGER_EVENT_INDEX=""
INCIDENT_TRIGGER_RESULT=""
if is_truthy "$DEMO_RUN_CRE"; then
  enable_receiver_reporter_for_demo

  if is_truthy "${SEPOLIA_FEEDS_MUTABLE}"; then
    HEALTHY_FEED_SYNC_UPDATED_AT_RAW="$(cast block latest --rpc-url "${TESTNET_RPC_URL}" --field timestamp 2>/dev/null || true)"
    HEALTHY_FEED_SYNC_UPDATED_AT="$(normalize_uint "${HEALTHY_FEED_SYNC_UPDATED_AT_RAW:-}" || true)"
    if [[ -z "${HEALTHY_FEED_SYNC_UPDATED_AT}" ]]; then
      HEALTHY_FEED_SYNC_UPDATED_AT="$(date +%s)"
    fi

    log "Syncing healthy heartbeat feed ${SEPOLIA_HEALTHY_HEARTBEAT_FEED} with updatedAt=${HEALTHY_FEED_SYNC_UPDATED_AT}."
    HEALTHY_FEED_SYNC_SEND_OUTPUT="$(
      cast send "${SEPOLIA_HEALTHY_HEARTBEAT_FEED}" "setUpdatedAt(uint256)" "${HEALTHY_FEED_SYNC_UPDATED_AT}" \
        --rpc-url "${TESTNET_RPC_URL}" \
        --private-key "${TESTNET_PRIVATE_KEY}" 2>&1
    )"
    HEALTHY_FEED_SYNC_TX_HASH="$(echo "${HEALTHY_FEED_SYNC_SEND_OUTPUT}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
    if [[ -z "${HEALTHY_FEED_SYNC_TX_HASH}" ]]; then
      echo "Failed to parse healthy feed sync tx hash." >&2
      echo "${HEALTHY_FEED_SYNC_SEND_OUTPUT}" >&2
      exit 1
    fi

    STALE_FEED_PRIME_UPDATED_AT=$((HEALTHY_FEED_SYNC_UPDATED_AT - SEPOLIA_HEARTBEAT_SECONDS - 300))
    if [[ "${STALE_FEED_PRIME_UPDATED_AT}" -le 0 ]]; then
      STALE_FEED_PRIME_UPDATED_AT=1
    fi
    log "Priming stale heartbeat feed ${SEPOLIA_STALE_HEARTBEAT_FEED} with updatedAt=${STALE_FEED_PRIME_UPDATED_AT}."
    STALE_FEED_PRIME_SEND_OUTPUT="$(
      cast send "${SEPOLIA_STALE_HEARTBEAT_FEED}" "setUpdatedAt(uint256)" "${STALE_FEED_PRIME_UPDATED_AT}" \
        --rpc-url "${TESTNET_RPC_URL}" \
        --private-key "${TESTNET_PRIVATE_KEY}" 2>&1
    )"
    STALE_FEED_PRIME_TX_HASH="$(echo "${STALE_FEED_PRIME_SEND_OUTPUT}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
    if [[ -z "${STALE_FEED_PRIME_TX_HASH}" ]]; then
      echo "Failed to parse stale feed prime tx hash." >&2
      echo "${STALE_FEED_PRIME_SEND_OUTPUT}" >&2
      exit 1
    fi
  fi

  log "Running CRE workflow phase 1."
  cre -R "${ROOT_DIR}/cre" -e "${CRE_RUNTIME_ENV_FILE}" -T production-settings workflow simulate ./oracle-hygiene-scan \
    --broadcast \
    --non-interactive \
    --trigger-index 0 | tee "$CRE_LOG_FILE"

  mapfile -t TX_HASHES < <(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "$CRE_LOG_FILE" | sed 's/txHash=//' | awk '!seen[$0]++')
  TX_HASHES_PHASE1=("${TX_HASHES[@]}")
  if [[ "${#TX_HASHES[@]}" -eq 0 ]]; then
    echo "No submission tx hashes found in phase-1 CRE output." >&2
    exit 1
  fi

  CRE_SMOKE_TX_HASH="$(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "$CRE_LOG_FILE" | sed 's/txHash=//' | tail -n 1 || true)"
  if [[ -n "$CRE_SMOKE_TX_HASH" && -f "$HANDOFF_FILE" ]]; then
    upsert_env_var "$HANDOFF_FILE" "CRE_SMOKE_TX_HASH" "$CRE_SMOKE_TX_HASH"
    upsert_env_var "$HANDOFF_FILE" "CRE_SMOKE_TX_URL" "${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
  fi

  HEARTBEAT_OK_COUNT="$(grep -c 'code=HEARTBEAT_OK' "$CRE_LOG_FILE" || true)"
  HEARTBEAT_EXCEEDED_COUNT="$(grep -c 'code=HEARTBEAT_EXCEEDED' "$CRE_LOG_FILE" || true)"
  HEARTBEAT_SOURCE_COUNT="$(grep -c 'source=heartbeat' "$CRE_LOG_FILE" || true)"
  PHASE1_COMPLIANT_COUNT="$(extract_status_summary_value "$CRE_LOG_FILE" compliant || true)"
  PHASE1_NON_COMPLIANT_COUNT="$(extract_status_summary_value "$CRE_LOG_FILE" nonCompliant || true)"
  if [[ -z "${PHASE1_COMPLIANT_COUNT}" ]]; then
    PHASE1_COMPLIANT_COUNT="$(extract_workflow_result_metric "$CRE_LOG_FILE" compliant || true)"
  fi
  if [[ -z "${PHASE1_NON_COMPLIANT_COUNT}" ]]; then
    PHASE1_NON_COMPLIANT_COUNT="$(extract_workflow_result_metric "$CRE_LOG_FILE" nonCompliant || true)"
  fi
  if [[ -z "${PHASE1_COMPLIANT_COUNT}" || -z "${PHASE1_NON_COMPLIANT_COUNT}" ]]; then
    echo "Missing phase-1 metrics in CRE output." >&2
    exit 1
  fi
  PHASE1_TARGET2_NON_COMPLIANT_COUNT="$(extract_target_summary_value "$CRE_LOG_FILE" 1 nonCompliant || true)"
  if [[ -z "${PHASE1_TARGET2_NON_COMPLIANT_COUNT}" ]]; then
    echo "Missing phase-1 target #2 non-compliant metric in CRE output." >&2
    exit 1
  fi
  if [[ "${PHASE1_NON_COMPLIANT_COUNT}" -eq 0 ]]; then
    echo "Expected at least one non-compliant finding in phase 1." >&2
    exit 1
  fi
  if [[ "${PHASE1_TARGET2_NON_COMPLIANT_COUNT}" -eq 0 ]]; then
    echo "Expected target #2 to be non-compliant in phase 1." >&2
    exit 1
  fi
  PHASE1_TARGET2_DEPRECATED_COUNT="$(extract_protocol_code_count "$CRE_LOG_FILE" "$SEPOLIA_TARGET2_PROTOCOL" "DEPRECATED_FEED")"
  if [[ "${PHASE1_TARGET2_DEPRECATED_COUNT}" -eq 0 ]]; then
    echo "Expected target #2 to be NON_COMPLIANT due to DEPRECATED_FEED in phase 1." >&2
    exit 1
  fi
  if [[ "${HEARTBEAT_EXCEEDED_COUNT}" -eq 0 || "${HEARTBEAT_SOURCE_COUNT}" -eq 0 ]]; then
    echo "Expected phase-1 heartbeat failure evidence (HEARTBEAT_EXCEEDED, source=heartbeat)." >&2
    exit 1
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

  if is_truthy "$DEMO_RUN_REMEDIATION_REPLAY"; then
    if ! is_truthy "${SEPOLIA_FEEDS_MUTABLE}"; then
      echo "Remediation replay requires mutable Sepolia demo feeds (DEMO_SEPOLIA_FEEDS_MUTABLE=true)." >&2
      exit 1
    fi

    REMEDIATION_UPDATED_AT_RAW="$(cast block latest --rpc-url "${TESTNET_RPC_URL}" --field timestamp 2>/dev/null || true)"
    REMEDIATION_UPDATED_AT="$(normalize_uint "${REMEDIATION_UPDATED_AT_RAW:-}" || true)"
    if [[ -z "${REMEDIATION_UPDATED_AT}" ]]; then
      REMEDIATION_UPDATED_AT="$(date +%s)"
    fi

    log "Applying remediation on stale heartbeat feed ${SEPOLIA_STALE_HEARTBEAT_FEED} with updatedAt=${REMEDIATION_UPDATED_AT}."
    REMEDIATION_SEND_OUTPUT="$(
      cast send "${SEPOLIA_STALE_HEARTBEAT_FEED}" "setUpdatedAt(uint256)" "${REMEDIATION_UPDATED_AT}" \
        --rpc-url "${TESTNET_RPC_URL}" \
        --private-key "${TESTNET_PRIVATE_KEY}" 2>&1
    )"
    REMEDIATION_TX_HASH="$(echo "${REMEDIATION_SEND_OUTPUT}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
    if [[ -z "${REMEDIATION_TX_HASH}" ]]; then
      echo "Failed to parse remediation tx hash." >&2
      echo "${REMEDIATION_SEND_OUTPUT}" >&2
      exit 1
    fi

    log "Running CRE workflow phase 2 after remediation."
    cre -R "${ROOT_DIR}/cre" -e "${CRE_RUNTIME_ENV_FILE}" -T production-settings workflow simulate ./oracle-hygiene-scan \
      --broadcast \
      --non-interactive \
      --trigger-index 0 | tee "$CRE_LOG_FILE_AFTER"

    mapfile -t TX_HASHES_PHASE2 < <(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "$CRE_LOG_FILE_AFTER" | sed 's/txHash=//' | awk '!seen[$0]++')
    if [[ "${#TX_HASHES_PHASE2[@]}" -eq 0 ]]; then
      echo "No submission tx hashes found in post-remediation CRE output." >&2
      exit 1
    fi
    mapfile -t TX_HASHES < <(printf '%s\n' "${TX_HASHES_PHASE1[@]}" "${TX_HASHES_PHASE2[@]}" | awk 'NF && !seen[$0]++')

    HEARTBEAT_OK_COUNT_AFTER="$(grep -c 'code=HEARTBEAT_OK' "$CRE_LOG_FILE_AFTER" || true)"
    HEARTBEAT_EXCEEDED_COUNT_AFTER="$(grep -c 'code=HEARTBEAT_EXCEEDED' "$CRE_LOG_FILE_AFTER" || true)"
    PHASE2_COMPLIANT_COUNT="$(extract_status_summary_value "$CRE_LOG_FILE_AFTER" compliant || true)"
    PHASE2_NON_COMPLIANT_COUNT="$(extract_status_summary_value "$CRE_LOG_FILE_AFTER" nonCompliant || true)"
    if [[ -z "${PHASE2_COMPLIANT_COUNT}" ]]; then
      PHASE2_COMPLIANT_COUNT="$(extract_workflow_result_metric "$CRE_LOG_FILE_AFTER" compliant || true)"
    fi
    if [[ -z "${PHASE2_NON_COMPLIANT_COUNT}" ]]; then
      PHASE2_NON_COMPLIANT_COUNT="$(extract_workflow_result_metric "$CRE_LOG_FILE_AFTER" nonCompliant || true)"
    fi
    if [[ -z "${PHASE2_COMPLIANT_COUNT}" || -z "${PHASE2_NON_COMPLIANT_COUNT}" ]]; then
      echo "Missing phase-2 metrics in CRE output." >&2
      exit 1
    fi
    PHASE2_TARGET2_NON_COMPLIANT_COUNT="$(extract_target_summary_value "$CRE_LOG_FILE_AFTER" 1 nonCompliant || true)"
    if [[ -z "${PHASE2_TARGET2_NON_COMPLIANT_COUNT}" ]]; then
      echo "Missing phase-2 target #2 non-compliant metric in CRE output." >&2
      exit 1
    fi
    PHASE2_TARGET2_DEPRECATED_COUNT="$(extract_protocol_code_count "$CRE_LOG_FILE_AFTER" "$SEPOLIA_TARGET2_PROTOCOL" "DEPRECATED_FEED")"
    if [[ "${PHASE2_TARGET2_DEPRECATED_COUNT}" -eq 0 ]]; then
      echo "Expected target #2 to remain NON_COMPLIANT due to DEPRECATED_FEED after remediation." >&2
      exit 1
    fi
    if [[ "${PHASE2_NON_COMPLIANT_COUNT}" -ge "${PHASE1_NON_COMPLIANT_COUNT}" ]]; then
      echo "Post-remediation non-compliant count did not decrease." >&2
      exit 1
    fi
    if [[ "${PHASE2_COMPLIANT_COUNT}" -le "${PHASE1_COMPLIANT_COUNT}" ]]; then
      echo "Post-remediation compliant count did not increase." >&2
      exit 1
    fi
    if [[ "${HEARTBEAT_EXCEEDED_COUNT_AFTER}" -ge "${HEARTBEAT_EXCEEDED_COUNT}" ]]; then
      echo "Heartbeat exceeded findings did not decrease after remediation." >&2
      exit 1
    fi
    if [[ "${PHASE2_TARGET2_NON_COMPLIANT_COUNT}" -eq 0 ]]; then
      echo "Expected target #2 to remain non-compliant after target #1 remediation." >&2
      exit 1
    fi
  fi

  disable_receiver_reporter_after_demo
fi

# shellcheck disable=SC1090
source "$HANDOFF_FILE"
readarray -t SEPOLIA_TARGET_LIST < <(echo "${SEPOLIA_PROTOCOL_TARGETS}" | tr ',' '\n' | sed '/^[[:space:]]*$/d')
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
    ensure_dashboard_dependencies

    log "Starting dashboard at ${DASHBOARD_URL}."
    (
      cd "${DASHBOARD_DIR}"
      NEXT_PUBLIC_SEPOLIA_RPC_URL="${TESTNET_RPC_URL}" \
      NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY="${ORACLE_REGISTRY_ADDRESS}" \
      NEXT_PUBLIC_SEPOLIA_START_BLOCK="${SEPOLIA_START_BLOCK_EFFECTIVE}" \
      bun run dev -- --hostname "${DASHBOARD_HOST}" --port "${DASHBOARD_PORT}"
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
echo "STALE_HEARTBEAT_FEED=${SEPOLIA_STALE_HEARTBEAT_FEED}"
echo "HEALTHY_HEARTBEAT_FEED=${SEPOLIA_HEALTHY_HEARTBEAT_FEED}"
echo "HEARTBEAT_SECONDS=${SEPOLIA_HEARTBEAT_SECONDS}"
for i in "${!SEPOLIA_TARGET_LIST[@]}"; do
  target="${SEPOLIA_TARGET_LIST[$i]}"
  if [[ -n "${target}" ]]; then
    suffix="$((i + 1))"
    echo "DASHBOARD_SHARE_LINK_${suffix}=${DASHBOARD_URL}/?network=sepolia&protocol=${target}"
  fi
done
if [[ -n "$CRE_SMOKE_TX_HASH" ]]; then
  echo "CRE_SMOKE_TX_HASH=${CRE_SMOKE_TX_HASH}"
  echo "CRE_SMOKE_TX_URL=${EXPLORER_TX_BASE_URL}${CRE_SMOKE_TX_HASH}"
fi
if [[ -n "${HEALTHY_FEED_SYNC_TX_HASH}" ]]; then
  echo "HEALTHY_FEED_SYNC_TX_HASH=${HEALTHY_FEED_SYNC_TX_HASH}"
fi
if [[ -n "${STALE_FEED_PRIME_TX_HASH}" ]]; then
  echo "STALE_FEED_PRIME_TX_HASH=${STALE_FEED_PRIME_TX_HASH}"
fi
if is_truthy "$DEMO_RUN_CRE"; then
  echo "HEARTBEAT_OK_COUNT=${HEARTBEAT_OK_COUNT}"
  echo "HEARTBEAT_EXCEEDED_COUNT=${HEARTBEAT_EXCEEDED_COUNT}"
  echo "HEARTBEAT_SOURCE_COUNT=${HEARTBEAT_SOURCE_COUNT}"
  echo "PHASE1_COMPLIANT_COUNT=${PHASE1_COMPLIANT_COUNT}"
  echo "PHASE1_NON_COMPLIANT_COUNT=${PHASE1_NON_COMPLIANT_COUNT}"
  echo "PHASE1_TARGET2_NON_COMPLIANT_COUNT=${PHASE1_TARGET2_NON_COMPLIANT_COUNT}"
  echo "PHASE1_TARGET2_DEPRECATED_COUNT=${PHASE1_TARGET2_DEPRECATED_COUNT}"
  if is_truthy "$DEMO_RUN_REMEDIATION_REPLAY"; then
    echo "REMEDIATION_REPLAY=true"
    echo "REMEDIATION_TX_HASH=${REMEDIATION_TX_HASH}"
    echo "PHASE2_COMPLIANT_COUNT=${PHASE2_COMPLIANT_COUNT}"
    echo "PHASE2_NON_COMPLIANT_COUNT=${PHASE2_NON_COMPLIANT_COUNT}"
    echo "PHASE2_TARGET2_NON_COMPLIANT_COUNT=${PHASE2_TARGET2_NON_COMPLIANT_COUNT}"
    echo "PHASE2_TARGET2_DEPRECATED_COUNT=${PHASE2_TARGET2_DEPRECATED_COUNT}"
    echo "HEARTBEAT_OK_COUNT_AFTER=${HEARTBEAT_OK_COUNT_AFTER}"
    echo "HEARTBEAT_EXCEEDED_COUNT_AFTER=${HEARTBEAT_EXCEEDED_COUNT_AFTER}"
    echo "REMEDIATION_STATUS_DELTA=NON_COMPLIANT:${PHASE1_NON_COMPLIANT_COUNT}->${PHASE2_NON_COMPLIANT_COUNT};COMPLIANT:${PHASE1_COMPLIANT_COUNT}->${PHASE2_COMPLIANT_COUNT}"
  else
    echo "REMEDIATION_REPLAY=false"
  fi
  echo "PHASE1_TX_HASH_COUNT=${#TX_HASHES_PHASE1[@]}"
  if [[ "${#TX_HASHES_PHASE1[@]}" -gt 0 ]]; then
    echo "PHASE1_LAST_TX_HASH=${TX_HASHES_PHASE1[-1]}"
  fi
  if is_truthy "$DEMO_RUN_REMEDIATION_REPLAY"; then
    echo "PHASE2_TX_HASH_COUNT=${#TX_HASHES_PHASE2[@]}"
    if [[ "${#TX_HASHES_PHASE2[@]}" -gt 0 ]]; then
      echo "PHASE2_LAST_TX_HASH=${TX_HASHES_PHASE2[-1]}"
    fi
  fi
  echo "TX_HASH_COUNT=${#TX_HASHES[@]}"
  if [[ "${#TX_HASHES[@]}" -gt 0 ]]; then
    echo "TX_HASH=${TX_HASHES[-1]}"
  fi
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
echo "NEXT_STEPS=Open DASHBOARD_SHARE_LINK_1..N and click Load reports"
