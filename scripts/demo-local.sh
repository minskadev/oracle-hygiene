#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
LOCAL_RPC_URL="${LOCAL_RPC_URL:-http://127.0.0.1:8545}"
LOCAL_CHAIN_SELECTOR="7759470850252068959"
DEMO_HEARTBEAT_SECONDS="${DEMO_HEARTBEAT_SECONDS:-1800}"
DEMO_DEPRECATED_FEED_ADDRESS="0x3333333333333333333333333333333333333333"
ANVIL_DEFAULT_PRIVATE_KEY="0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80"
DASHBOARD_DIR="${ROOT_DIR}/apps/dashboard"
DASHBOARD_ENV_FILE="${DASHBOARD_ENV_FILE:-${DASHBOARD_DIR}/.env}"
DASHBOARD_HOST="${DASHBOARD_HOST:-127.0.0.1}"
DASHBOARD_PORT="${DASHBOARD_PORT:-3000}"
DASHBOARD_LOG_FILE="${DASHBOARD_LOG_FILE:-/tmp/oracle-hygiene-dashboard.log}"
DASHBOARD_META_FILE="${DASHBOARD_META_FILE:-/tmp/oracle-hygiene-dashboard.meta}"
DEMO_START_DASHBOARD="${DEMO_START_DASHBOARD:-true}"
DEMO_UPDATE_DASHBOARD_ENV="${DEMO_UPDATE_DASHBOARD_ENV:-true}"
DEMO_RUN_REMEDIATION_REPLAY="${DEMO_RUN_REMEDIATION_REPLAY:-true}"
DEMO_RUN_INCIDENT_TRIGGER="${DEMO_RUN_INCIDENT_TRIGGER:-true}"
DEMO_DEPRECATION_OVERRIDES_ENABLED="${DEMO_DEPRECATION_OVERRIDES_ENABLED:-true}"

ORACLE_STATUS_UPDATED_TOPIC0="0x701dc46bd5b2c585b3fc6007e2d6d90d11df820d156491dd6f480c96440233cc"

PROJECT_YAML="${ROOT_DIR}/cre/project.yaml"
WORKFLOW_CONFIG="${ROOT_DIR}/cre/oracle-hygiene-scan/config.staging.json"
HEARTBEAT_FIXTURE="${ROOT_DIR}/cre/data/feeds/heartbeats/${LOCAL_CHAIN_SELECTOR}.json"

ANVIL_STARTED_BY_SCRIPT=0
ANVIL_PID=""
PROJECT_BACKUP=""
CONFIG_BACKUP=""
HEARTBEAT_BACKUP=""
DEPLOY_LOG_FILE=""
CRE_ENV_FILE=""
CRE_OUTPUT_FILE=""
CRE_OUTPUT_FILE_AFTER=""
INCIDENT_TRIGGER_LOG_FILE=""
BASE_CRE_ENV_FILE="${BASE_CRE_ENV_FILE:-${ROOT_DIR}/cre/.env}"

log() {
  echo "[demo-local] $*"
}

cleanup() {
  if [[ -n "${PROJECT_BACKUP}" && -f "${PROJECT_BACKUP}" ]]; then
    cp "${PROJECT_BACKUP}" "${PROJECT_YAML}" || true
  fi
  if [[ -n "${CONFIG_BACKUP}" && -f "${CONFIG_BACKUP}" ]]; then
    cp "${CONFIG_BACKUP}" "${WORKFLOW_CONFIG}" || true
  fi
  if [[ -n "${HEARTBEAT_BACKUP}" && -f "${HEARTBEAT_BACKUP}" ]]; then
    cp "${HEARTBEAT_BACKUP}" "${HEARTBEAT_FIXTURE}" || true
  fi
  if [[ "${ANVIL_STARTED_BY_SCRIPT}" -eq 1 && -n "${ANVIL_PID}" ]]; then
    case "${DEMO_KEEP_ANVIL_RUNNING:-true}" in
      true|TRUE|1|yes|YES)
        log "Leaving Anvil running at ${LOCAL_RPC_URL} (pid ${ANVIL_PID})."
        log "Stop it with: kill ${ANVIL_PID}"
        ;;
      *)
        kill "${ANVIL_PID}" >/dev/null 2>&1 || true
        ;;
    esac
  fi
  rm -f "${PROJECT_BACKUP}" "${CONFIG_BACKUP}" "${HEARTBEAT_BACKUP}" "${DEPLOY_LOG_FILE}" "${CRE_ENV_FILE}" "${CRE_OUTPUT_FILE}" "${CRE_OUTPUT_FILE_AFTER}" "${INCIDENT_TRIGGER_LOG_FILE}" || true
}

trap cleanup EXIT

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

is_truthy() {
  case "$1" in
    true|TRUE|1|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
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
  cat > "${DASHBOARD_META_FILE}" <<EOF
PID=${pid}
RPC_URL=${LOCAL_RPC_URL}
ORACLE_REGISTRY=${ORACLE_REGISTRY}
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

extract_address() {
  local key="$1"
  grep -Eo "${key}=0x[0-9a-fA-F]{40}" "${DEPLOY_LOG_FILE}" | tail -n 1 | cut -d "=" -f 2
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
  local summary_line
  summary_line="$(grep 'statusSummary ' "${file}" | tail -n 1 || true)"
  if [[ -z "${summary_line}" ]]; then
    return 1
  fi

  echo "${summary_line}" | sed -nE "s/.*${key}=([0-9]+).*/\1/p"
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

require_cmd forge
require_cmd cast
require_cmd cre
require_cmd anvil
require_cmd node
if is_truthy "${DEMO_START_DASHBOARD}"; then
  require_cmd bun
fi

PROJECT_BACKUP="$(mktemp /tmp/oracle-hygiene-project.XXXXXX.yaml)"
CONFIG_BACKUP="$(mktemp /tmp/oracle-hygiene-config.XXXXXX.json)"
HEARTBEAT_BACKUP="$(mktemp /tmp/oracle-hygiene-heartbeats.XXXXXX.json)"
DEPLOY_LOG_FILE="$(mktemp /tmp/oracle-hygiene-deploy-log.XXXXXX.log)"
CRE_ENV_FILE="$(mktemp /tmp/oracle-hygiene-cre-env.XXXXXX)"
CRE_OUTPUT_FILE="$(mktemp /tmp/oracle-hygiene-cre-output.XXXXXX.log)"
CRE_OUTPUT_FILE_AFTER="$(mktemp /tmp/oracle-hygiene-cre-output-after.XXXXXX.log)"
INCIDENT_TRIGGER_LOG_FILE="$(mktemp /tmp/oracle-hygiene-incident-trigger.XXXXXX.log)"

cp "${PROJECT_YAML}" "${PROJECT_BACKUP}"
cp "${WORKFLOW_CONFIG}" "${CONFIG_BACKUP}"
cp "${HEARTBEAT_FIXTURE}" "${HEARTBEAT_BACKUP}"

if cast chain-id --rpc-url "${LOCAL_RPC_URL}" >/dev/null 2>&1; then
  log "Anvil is already running at ${LOCAL_RPC_URL}."
else
  case "${LOCAL_RPC_URL}" in
    http://127.0.0.1:8545|http://localhost:8545)
      log "Anvil not detected on ${LOCAL_RPC_URL}; starting a local instance."
      anvil --host 127.0.0.1 --port 8545 >/tmp/oracle-hygiene-anvil.log 2>&1 &
      ANVIL_PID="$!"
      ANVIL_STARTED_BY_SCRIPT=1

      for _ in $(seq 1 30); do
        if cast chain-id --rpc-url "${LOCAL_RPC_URL}" >/dev/null 2>&1; then
          break
        fi
        sleep 1
      done

      if ! cast chain-id --rpc-url "${LOCAL_RPC_URL}" >/dev/null 2>&1; then
        echo "Failed to start Anvil. Check /tmp/oracle-hygiene-anvil.log." >&2
        exit 1
      fi
      ;;
    *)
      echo "No RPC detected at ${LOCAL_RPC_URL}. Start your local node and rerun." >&2
      exit 1
      ;;
  esac
fi

LOCAL_DEPLOY_PRIVATE_KEY="${LOCAL_PRIVATE_KEY:-${ANVIL_DEFAULT_PRIVATE_KEY}}"
CRE_PRIVATE_KEY_RAW="${CRE_ETH_PRIVATE_KEY:-${LOCAL_DEPLOY_PRIVATE_KEY}}"
CRE_PRIVATE_KEY_HEX="${CRE_PRIVATE_KEY_RAW#0x}"

if [[ ! "${CRE_PRIVATE_KEY_HEX}" =~ ^[0-9a-fA-F]{64}$ ]]; then
  echo "CRE signer key must be 64 hex chars (with or without 0x)." >&2
  exit 1
fi

if [[ ! "${DEMO_HEARTBEAT_SECONDS}" =~ ^[0-9]+$ || "${DEMO_HEARTBEAT_SECONDS}" -le 0 ]]; then
  echo "DEMO_HEARTBEAT_SECONDS must be a positive integer." >&2
  exit 1
fi

if [[ -f "${BASE_CRE_ENV_FILE}" ]]; then
  cp "${BASE_CRE_ENV_FILE}" "${CRE_ENV_FILE}"
else
  : > "${CRE_ENV_FILE}"
fi
upsert_env_var "${CRE_ENV_FILE}" "CRE_ETH_PRIVATE_KEY" "${CRE_PRIVATE_KEY_HEX}"
upsert_env_var "${CRE_ENV_FILE}" "ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED" "${DEMO_DEPRECATION_OVERRIDES_ENABLED}"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_ENABLED"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_REPO"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_TOKEN"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_LABELS"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_ASSIGNEE"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_COMMENT_ON_REPEAT"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE"
append_env_var_if_set "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_ISSUE_TITLE_PREFIX"
append_env_var_if_set "${CRE_ENV_FILE}" "GITHUB_TOKEN"
if [[ -z "${ORACLE_HYGIENE_GITHUB_TOKEN:-}" && -n "${GITHUB_TOKEN:-}" ]]; then
  upsert_env_var "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_TOKEN" "${GITHUB_TOKEN}"
fi
if [[ -z "${ORACLE_HYGIENE_GITHUB_TOKEN:-}" && -z "${GITHUB_TOKEN:-}" ]]; then
  # CRE resolves secrets before runtime; keep local demo runnable without requiring a real GitHub token.
  upsert_env_var "${CRE_ENV_FILE}" "ORACLE_HYGIENE_GITHUB_TOKEN" "demo-placeholder-token"
fi

log "Deploying OracleRegistry + OracleRegistryReceiver + MockCREForwarder + DemoLendingProtocol with heartbeat fixtures."
LOCAL_PRIVATE_KEY="${LOCAL_DEPLOY_PRIVATE_KEY}" \
ALLOWLIST_RECEIVER=true \
forge script script/DeployLocalDemoStack.s.sol:DeployLocalDemoStack \
  --rpc-url "${LOCAL_RPC_URL}" \
  --broadcast | tee "${DEPLOY_LOG_FILE}"

ORACLE_REGISTRY="$(extract_address DEMO_ORACLE_REGISTRY)"
ORACLE_REGISTRY_RECEIVER="$(extract_address DEMO_ORACLE_REGISTRY_RECEIVER)"
MOCK_CRE_FORWARDER="$(extract_address DEMO_MOCK_CRE_FORWARDER)"
DEMO_LENDING_PROTOCOL="$(extract_address DEMO_LENDING_PROTOCOL)"
DEMO_STALE_HEARTBEAT_FEED="$(extract_address DEMO_STALE_HEARTBEAT_FEED)"
DEMO_HEALTHY_HEARTBEAT_FEED="$(extract_address DEMO_HEALTHY_HEARTBEAT_FEED)"

if [[ -z "${ORACLE_REGISTRY}" || -z "${ORACLE_REGISTRY_RECEIVER}" || -z "${MOCK_CRE_FORWARDER}" || -z "${DEMO_LENDING_PROTOCOL}" || -z "${DEMO_STALE_HEARTBEAT_FEED}" || -z "${DEMO_HEALTHY_HEARTBEAT_FEED}" ]]; then
  echo "Failed to parse deployment outputs from ${DEPLOY_LOG_FILE}." >&2
  exit 1
fi

if ! awk -v forwarder="${MOCK_CRE_FORWARDER}" '
  BEGIN {
    in_staging = 0
    replaced = 0
  }
  {
    if ($0 ~ /^staging-settings:/) {
      in_staging = 1
    } else if ($0 ~ /^[^[:space:]]/ && $0 !~ /^staging-settings:/) {
      in_staging = 0
    }

    if (in_staging && !replaced && $0 ~ /^[[:space:]]*forwarder:[[:space:]]*"/) {
      sub(/forwarder:[[:space:]]*"[^"]*"/, "forwarder: \"" forwarder "\"")
      replaced = 1
    }

    print
  }
  END {
    if (!replaced) {
      exit 1
    }
  }
' "${PROJECT_BACKUP}" > "${PROJECT_YAML}"; then
  echo "Failed to update staging forwarder in ${PROJECT_YAML}." >&2
  exit 1
fi

cat > "${WORKFLOW_CONFIG}" <<EOF
{
  "schedule": "*/30 * * * * *",
  "verifyFeeds": true,
  "evm": {
    "chainSelectorName": "anvil-devnet",
    "isTestnet": true,
    "registryAddress": "${ORACLE_REGISTRY}",
    "reportReceiverAddress": "${ORACLE_REGISTRY_RECEIVER}",
    "gasLimit": "800000"
  },
  "targets": [
    {
      "chainId": "${LOCAL_CHAIN_SELECTOR}",
      "protocolAddress": "${DEMO_LENDING_PROTOCOL}",
      "label": "anvil-demo-heartbeat-exceeded",
      "adapter": {
        "type": "abi-getter"
      }
    },
    {
      "chainId": "${LOCAL_CHAIN_SELECTOR}",
      "protocolAddress": "${DEMO_LENDING_PROTOCOL}",
      "label": "anvil-demo-heartbeat-ok",
      "adapter": {
        "type": "static",
        "feeds": ["${DEMO_HEALTHY_HEARTBEAT_FEED}"]
      }
    },
    {
      "chainId": "${LOCAL_CHAIN_SELECTOR}",
      "protocolAddress": "${DEMO_LENDING_PROTOCOL}",
      "label": "anvil-demo-deprecated-static",
      "verifyFeeds": false,
      "adapter": {
        "type": "static",
        "feeds": ["${DEMO_DEPRECATED_FEED_ADDRESS}"]
      }
    }
  ]
}
EOF
apply_github_notifications_config "${WORKFLOW_CONFIG}" "${CRE_ENV_FILE}"
apply_feed_status_config "${WORKFLOW_CONFIG}" "${DEMO_DEPRECATION_OVERRIDES_ENABLED}"

cat > "${HEARTBEAT_FIXTURE}" <<EOF
{
  "heartbeats": [
    {
      "address": "${DEMO_STALE_HEARTBEAT_FEED}",
      "heartbeatSeconds": PLACEHOLDER_HEARTBEAT_SECONDS
    },
    {
      "address": "${DEMO_HEALTHY_HEARTBEAT_FEED}",
      "heartbeatSeconds": PLACEHOLDER_HEARTBEAT_SECONDS
    }
  ]
}
EOF

START_BLOCK="$(cast block-number --rpc-url "${LOCAL_RPC_URL}")"
SYSTEM_NOW_TS="$(date +%s)"
CHAIN_NOW_TS_RAW="$(cast block latest --rpc-url "${LOCAL_RPC_URL}" --field timestamp 2>/dev/null || true)"
CHAIN_NOW_TS="$(normalize_uint "${CHAIN_NOW_TS_RAW:-}" || true)"
CHAIN_TIME_DRIFT_SECONDS=0
DEMO_EFFECTIVE_HEARTBEAT_SECONDS="${DEMO_HEARTBEAT_SECONDS}"

if [[ -n "${CHAIN_NOW_TS}" && "${SYSTEM_NOW_TS}" -gt "${CHAIN_NOW_TS}" ]]; then
  CHAIN_TIME_DRIFT_SECONDS="$((SYSTEM_NOW_TS - CHAIN_NOW_TS))"
  DEMO_EFFECTIVE_HEARTBEAT_SECONDS="$((DEMO_HEARTBEAT_SECONDS + CHAIN_TIME_DRIFT_SECONDS))"
fi

sed -i "s/PLACEHOLDER_HEARTBEAT_SECONDS/${DEMO_EFFECTIVE_HEARTBEAT_SECONDS}/g" "${HEARTBEAT_FIXTURE}"
log "Heartbeat threshold seconds: base=${DEMO_HEARTBEAT_SECONDS} chain_drift=${CHAIN_TIME_DRIFT_SECONDS} effective=${DEMO_EFFECTIVE_HEARTBEAT_SECONDS}"

if is_truthy "${DEMO_UPDATE_DASHBOARD_ENV}"; then
  touch "${DASHBOARD_ENV_FILE}"
  upsert_env_var "${DASHBOARD_ENV_FILE}" "NEXT_PUBLIC_LOCAL_RPC_URL" "${LOCAL_RPC_URL}"
  upsert_env_var "${DASHBOARD_ENV_FILE}" "NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY" "${ORACLE_REGISTRY}"
  upsert_env_var "${DASHBOARD_ENV_FILE}" "NEXT_PUBLIC_LOCAL_START_BLOCK" "${START_BLOCK}"
  echo "Updated dashboard env: ${DASHBOARD_ENV_FILE}"
fi

HEALTHY_FEED_SYNC_TX_HASH=""
TX_HASHES=()
TX_HASHES_PHASE1=()
TX_HASHES_PHASE2=()
HEALTHY_FEED_SYNC_TS="$(date +%s)"
log "Syncing healthy heartbeat feed freshness with updatedAt=${HEALTHY_FEED_SYNC_TS}."
HEALTHY_FEED_SYNC_SEND_OUTPUT="$(
  cast send "${DEMO_HEALTHY_HEARTBEAT_FEED}" "setUpdatedAt(uint256)" "${HEALTHY_FEED_SYNC_TS}" \
    --rpc-url "${LOCAL_RPC_URL}" \
    --private-key "${LOCAL_DEPLOY_PRIVATE_KEY}" 2>&1
)"
HEALTHY_FEED_SYNC_TX_HASH="$(echo "${HEALTHY_FEED_SYNC_SEND_OUTPUT}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
if [[ -z "${HEALTHY_FEED_SYNC_TX_HASH}" ]]; then
  echo "Failed to parse healthy feed sync tx hash." >&2
  echo "${HEALTHY_FEED_SYNC_SEND_OUTPUT}" >&2
  exit 1
fi

log "Running CRE workflow once."
cre -R "${ROOT_DIR}/cre" -e "${CRE_ENV_FILE}" -T staging-settings workflow simulate "${ROOT_DIR}/cre/oracle-hygiene-scan" \
  --broadcast \
  --non-interactive \
  --trigger-index 0 | tee "${CRE_OUTPUT_FILE}"

mapfile -t TX_HASHES < <(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "${CRE_OUTPUT_FILE}" | sed 's/txHash=//' | awk '!seen[$0]++')
TX_HASHES_PHASE1=("${TX_HASHES[@]}")
if [[ "${#TX_HASHES[@]}" -eq 0 ]]; then
  echo "No submission tx hashes found in CRE output." >&2
  exit 1
fi

HEARTBEAT_OK_COUNT="$(grep -c 'code=HEARTBEAT_OK' "${CRE_OUTPUT_FILE}" || true)"
HEARTBEAT_EXCEEDED_COUNT="$(grep -c 'code=HEARTBEAT_EXCEEDED' "${CRE_OUTPUT_FILE}" || true)"
DEPRECATED_FEED_COUNT="$(grep -c 'code=DEPRECATED_FEED' "${CRE_OUTPUT_FILE}" || true)"
HEARTBEAT_SOURCE_COUNT="$(grep -c 'source=heartbeat' "${CRE_OUTPUT_FILE}" || true)"

PHASE1_COMPLIANT_COUNT="$(extract_status_summary_value "${CRE_OUTPUT_FILE}" compliant || true)"
PHASE1_NON_COMPLIANT_COUNT="$(extract_status_summary_value "${CRE_OUTPUT_FILE}" nonCompliant || true)"
if [[ -z "${PHASE1_COMPLIANT_COUNT}" ]]; then
  PHASE1_COMPLIANT_COUNT="$(extract_workflow_result_metric "${CRE_OUTPUT_FILE}" compliant || true)"
fi
if [[ -z "${PHASE1_NON_COMPLIANT_COUNT}" ]]; then
  PHASE1_NON_COMPLIANT_COUNT="$(extract_workflow_result_metric "${CRE_OUTPUT_FILE}" nonCompliant || true)"
fi
if [[ -z "${PHASE1_COMPLIANT_COUNT}" || -z "${PHASE1_NON_COMPLIANT_COUNT}" ]]; then
  echo "Missing first-pass metrics in CRE output." >&2
  exit 1
fi
if [[ "${PHASE1_NON_COMPLIANT_COUNT}" -eq 0 ]]; then
  echo "Expected at least one non-compliant finding in phase 1." >&2
  exit 1
fi
if [[ "${HEARTBEAT_OK_COUNT}" -eq 0 || "${HEARTBEAT_EXCEEDED_COUNT}" -eq 0 || "${HEARTBEAT_SOURCE_COUNT}" -eq 0 || "${DEPRECATED_FEED_COUNT}" -eq 0 ]]; then
  log "Code-level evidence lines incomplete; continuing with parsed simulation metrics for deterministic validation."
fi

REMEDIATION_TX_HASH=""
PHASE2_COMPLIANT_COUNT=""
PHASE2_NON_COMPLIANT_COUNT=""
HEARTBEAT_EXCEEDED_COUNT_AFTER=""
HEARTBEAT_OK_COUNT_AFTER=""
DEPRECATED_FEED_COUNT_AFTER=""
INCIDENT_TRIGGER_EXECUTED="false"
INCIDENT_TRIGGER_TX_HASH=""
INCIDENT_TRIGGER_EVENT_INDEX=""
INCIDENT_TRIGGER_RESULT=""

if is_truthy "${DEMO_RUN_INCIDENT_TRIGGER}"; then
  INCIDENT_TRIGGER_TX_HASH="$(extract_non_compliant_tx_hash "${CRE_OUTPUT_FILE}" || true)"
  if [[ -z "${INCIDENT_TRIGGER_TX_HASH}" ]]; then
    if ! has_non_compliant_finding "${CRE_OUTPUT_FILE}"; then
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
        "${LOCAL_RPC_URL}" \
        "${ORACLE_STATUS_UPDATED_TOPIC0}" || true
    )"
    if [[ -z "${INCIDENT_TRIGGER_EVENT_INDEX}" ]]; then
      echo "Failed to locate OracleStatusUpdated event index in tx ${INCIDENT_TRIGGER_TX_HASH}." >&2
      exit 1
    fi

    log "Running CRE workflow incident trigger for tx=${INCIDENT_TRIGGER_TX_HASH} eventIndex=${INCIDENT_TRIGGER_EVENT_INDEX}."
    cre -R "${ROOT_DIR}/cre" -e "${CRE_ENV_FILE}" -T staging-settings workflow simulate "${ROOT_DIR}/cre/oracle-hygiene-scan" \
      --non-interactive \
      --trigger-index 1 \
      --evm-tx-hash "${INCIDENT_TRIGGER_TX_HASH}" \
      --evm-event-index "${INCIDENT_TRIGGER_EVENT_INDEX}" | tee "${INCIDENT_TRIGGER_LOG_FILE}"

    INCIDENT_TRIGGER_EXECUTED="true"
    INCIDENT_TRIGGER_RESULT="$(grep 'nonCompliantIncident result' "${INCIDENT_TRIGGER_LOG_FILE}" | tail -n 1 || true)"
  fi
fi

if is_truthy "${DEMO_RUN_REMEDIATION_REPLAY}"; then
  REMEDIATION_UPDATED_AT_RAW="$(cast block latest --rpc-url "${LOCAL_RPC_URL}" --field timestamp 2>/dev/null || true)"
  REMEDIATION_UPDATED_AT="$(normalize_uint "${REMEDIATION_UPDATED_AT_RAW:-}" || true)"
  if [[ -z "${REMEDIATION_UPDATED_AT}" ]]; then
    REMEDIATION_UPDATED_AT="$(date +%s)"
  fi

  log "Applying remediation on stale heartbeat feed by setting updatedAt=${REMEDIATION_UPDATED_AT}."
  REMEDIATION_SEND_OUTPUT="$(
    cast send "${DEMO_STALE_HEARTBEAT_FEED}" "setUpdatedAt(uint256)" "${REMEDIATION_UPDATED_AT}" \
      --rpc-url "${LOCAL_RPC_URL}" \
      --private-key "${LOCAL_DEPLOY_PRIVATE_KEY}" 2>&1
  )"
  REMEDIATION_TX_HASH="$(echo "${REMEDIATION_SEND_OUTPUT}" | grep -Eo '0x[0-9a-fA-F]{64}' | head -n 1 || true)"
  if [[ -z "${REMEDIATION_TX_HASH}" ]]; then
    echo "Failed to parse remediation tx hash." >&2
    echo "${REMEDIATION_SEND_OUTPUT}" >&2
    exit 1
  fi

  log "Running CRE workflow second pass after remediation."
  cre -R "${ROOT_DIR}/cre" -e "${CRE_ENV_FILE}" -T staging-settings workflow simulate "${ROOT_DIR}/cre/oracle-hygiene-scan" \
    --broadcast \
    --non-interactive \
    --trigger-index 0 | tee "${CRE_OUTPUT_FILE_AFTER}"

  mapfile -t TX_HASHES_PHASE2 < <(grep -Eo 'txHash=0x[0-9a-fA-F]{64}' "${CRE_OUTPUT_FILE_AFTER}" | sed 's/txHash=//' | awk '!seen[$0]++')
  if [[ "${#TX_HASHES_PHASE2[@]}" -eq 0 ]]; then
    echo "No submission tx hashes found in post-remediation CRE output." >&2
    exit 1
  fi

  mapfile -t TX_HASHES < <(printf '%s\n' "${TX_HASHES_PHASE1[@]}" "${TX_HASHES_PHASE2[@]}" | awk 'NF && !seen[$0]++')

  HEARTBEAT_OK_COUNT_AFTER="$(grep -c 'code=HEARTBEAT_OK' "${CRE_OUTPUT_FILE_AFTER}" || true)"
  HEARTBEAT_EXCEEDED_COUNT_AFTER="$(grep -c 'code=HEARTBEAT_EXCEEDED' "${CRE_OUTPUT_FILE_AFTER}" || true)"
  DEPRECATED_FEED_COUNT_AFTER="$(grep -c 'code=DEPRECATED_FEED' "${CRE_OUTPUT_FILE_AFTER}" || true)"
  PHASE2_COMPLIANT_COUNT="$(extract_status_summary_value "${CRE_OUTPUT_FILE_AFTER}" compliant || true)"
  PHASE2_NON_COMPLIANT_COUNT="$(extract_status_summary_value "${CRE_OUTPUT_FILE_AFTER}" nonCompliant || true)"
  if [[ -z "${PHASE2_COMPLIANT_COUNT}" ]]; then
    PHASE2_COMPLIANT_COUNT="$(extract_workflow_result_metric "${CRE_OUTPUT_FILE_AFTER}" compliant || true)"
  fi
  if [[ -z "${PHASE2_NON_COMPLIANT_COUNT}" ]]; then
    PHASE2_NON_COMPLIANT_COUNT="$(extract_workflow_result_metric "${CRE_OUTPUT_FILE_AFTER}" nonCompliant || true)"
  fi

  if [[ -z "${PHASE2_COMPLIANT_COUNT}" || -z "${PHASE2_NON_COMPLIANT_COUNT}" ]]; then
    echo "Missing post-remediation metrics in CRE output." >&2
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
  if [[ "${HEARTBEAT_EXCEEDED_COUNT_AFTER}" -ne 0 ]]; then
    echo "Heartbeat exceeded findings still present after remediation." >&2
    exit 1
  fi
fi

DASHBOARD_URL="http://${DASHBOARD_HOST}:${DASHBOARD_PORT}"
DASHBOARD_SHARE_LINK="${DASHBOARD_URL}/?network=local&protocol=${DEMO_LENDING_PROTOCOL}"

echo
echo "DEMO_PROTOCOL=${DEMO_LENDING_PROTOCOL}"
echo "ORACLE_REGISTRY=${ORACLE_REGISTRY}"
echo "ORACLE_REGISTRY_RECEIVER=${ORACLE_REGISTRY_RECEIVER}"
echo "MOCK_CRE_FORWARDER=${MOCK_CRE_FORWARDER}"
echo "STALE_HEARTBEAT_FEED=${DEMO_STALE_HEARTBEAT_FEED}"
echo "HEALTHY_HEARTBEAT_FEED=${DEMO_HEALTHY_HEARTBEAT_FEED}"
echo "DEPRECATED_FEED=${DEMO_DEPRECATED_FEED_ADDRESS}"
echo "HEARTBEAT_SECONDS_BASE=${DEMO_HEARTBEAT_SECONDS}"
echo "HEARTBEAT_SECONDS_EFFECTIVE=${DEMO_EFFECTIVE_HEARTBEAT_SECONDS}"
echo "CHAIN_TIME_DRIFT_SECONDS=${CHAIN_TIME_DRIFT_SECONDS}"
echo "HEARTBEAT_OK_COUNT=${HEARTBEAT_OK_COUNT}"
echo "HEARTBEAT_EXCEEDED_COUNT=${HEARTBEAT_EXCEEDED_COUNT}"
echo "DEPRECATED_FEED_COUNT=${DEPRECATED_FEED_COUNT}"
echo "HEALTHY_FEED_SYNC_TX_HASH=${HEALTHY_FEED_SYNC_TX_HASH}"
echo "PHASE1_COMPLIANT_COUNT=${PHASE1_COMPLIANT_COUNT}"
echo "PHASE1_NON_COMPLIANT_COUNT=${PHASE1_NON_COMPLIANT_COUNT}"
if is_truthy "${DEMO_RUN_REMEDIATION_REPLAY}"; then
  echo "REMEDIATION_REPLAY=true"
  echo "REMEDIATION_TX_HASH=${REMEDIATION_TX_HASH}"
  echo "PHASE2_COMPLIANT_COUNT=${PHASE2_COMPLIANT_COUNT}"
  echo "PHASE2_NON_COMPLIANT_COUNT=${PHASE2_NON_COMPLIANT_COUNT}"
  echo "HEARTBEAT_OK_COUNT_AFTER=${HEARTBEAT_OK_COUNT_AFTER}"
  echo "HEARTBEAT_EXCEEDED_COUNT_AFTER=${HEARTBEAT_EXCEEDED_COUNT_AFTER}"
  echo "DEPRECATED_FEED_COUNT_AFTER=${DEPRECATED_FEED_COUNT_AFTER}"
  echo "REMEDIATION_STATUS_DELTA=NON_COMPLIANT:${PHASE1_NON_COMPLIANT_COUNT}->${PHASE2_NON_COMPLIANT_COUNT};COMPLIANT:${PHASE1_COMPLIANT_COUNT}->${PHASE2_COMPLIANT_COUNT}"
else
  echo "REMEDIATION_REPLAY=false"
fi
echo "PHASE1_TX_HASH_COUNT=${#TX_HASHES_PHASE1[@]}"
if [[ "${#TX_HASHES_PHASE1[@]}" -gt 0 ]]; then
  echo "PHASE1_LAST_TX_HASH=${TX_HASHES_PHASE1[-1]}"
fi
if is_truthy "${DEMO_RUN_REMEDIATION_REPLAY}"; then
  echo "PHASE2_TX_HASH_COUNT=${#TX_HASHES_PHASE2[@]}"
  if [[ "${#TX_HASHES_PHASE2[@]}" -gt 0 ]]; then
    echo "PHASE2_LAST_TX_HASH=${TX_HASHES_PHASE2[-1]}"
  fi
fi
echo "TX_HASH_COUNT=${#TX_HASHES[@]}"
if [[ "${#TX_HASHES[@]}" -gt 0 ]]; then
  echo "TX_HASH=${TX_HASHES[-1]}"
fi
if is_truthy "${DEMO_RUN_INCIDENT_TRIGGER}"; then
  echo "INCIDENT_TRIGGER_EXECUTED=${INCIDENT_TRIGGER_EXECUTED}"
  echo "INCIDENT_TRIGGER_TX_HASH=${INCIDENT_TRIGGER_TX_HASH}"
  echo "INCIDENT_TRIGGER_EVENT_INDEX=${INCIDENT_TRIGGER_EVENT_INDEX}"
  if [[ -n "${INCIDENT_TRIGGER_RESULT}" ]]; then
    echo "INCIDENT_TRIGGER_RESULT=${INCIDENT_TRIGGER_RESULT}"
  fi
fi
if is_truthy "${DEMO_START_DASHBOARD}"; then
  SHOULD_START_DASHBOARD=1

  if is_port_open "${DASHBOARD_HOST}" "${DASHBOARD_PORT}"; then
    DASHBOARD_RESTART_REASON=""
    META_PID="$(dashboard_meta_value PID || true)"
    META_RPC_URL="$(dashboard_meta_value RPC_URL || true)"
    META_ORACLE_REGISTRY="$(dashboard_meta_value ORACLE_REGISTRY || true)"
    META_HOST="$(dashboard_meta_value HOST || true)"
    META_PORT="$(dashboard_meta_value PORT || true)"

    if [[ -z "${META_RPC_URL}" || -z "${META_ORACLE_REGISTRY}" || -z "${META_HOST}" || -z "${META_PORT}" ]]; then
      DASHBOARD_RESTART_REASON="missing dashboard metadata"
    elif [[ "${META_RPC_URL}" != "${LOCAL_RPC_URL}" ]]; then
      DASHBOARD_RESTART_REASON="RPC changed (${META_RPC_URL} -> ${LOCAL_RPC_URL})"
    elif [[ "${META_ORACLE_REGISTRY}" != "${ORACLE_REGISTRY}" ]]; then
      DASHBOARD_RESTART_REASON="registry changed (${META_ORACLE_REGISTRY} -> ${ORACLE_REGISTRY})"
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
      log "Dashboard already running at http://${DASHBOARD_HOST}:${DASHBOARD_PORT} with matching config."
    fi
  fi

  if [[ "${SHOULD_START_DASHBOARD}" -eq 1 ]]; then
    ensure_dashboard_dependencies

    log "Starting dashboard at http://${DASHBOARD_HOST}:${DASHBOARD_PORT}."
    (
      cd "${DASHBOARD_DIR}"
      NEXT_PUBLIC_LOCAL_RPC_URL="${LOCAL_RPC_URL}" \
      NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY="${ORACLE_REGISTRY}" \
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
    write_dashboard_meta "${DASHBOARD_PID}"
    echo "DASHBOARD_PID=${DASHBOARD_PID}"
    echo "DASHBOARD_LOGS=${DASHBOARD_LOG_FILE}"
  fi
  echo "DASHBOARD_URL=${DASHBOARD_URL}"
  echo "DASHBOARD_SHARE_LINK=${DASHBOARD_SHARE_LINK}"
  echo "NEXT_STEPS=Open ${DASHBOARD_URL} and load reports for protocol ${DEMO_LENDING_PROTOCOL}"
else
  echo "DASHBOARD_URL=${DASHBOARD_URL}"
  echo "DASHBOARD_SHARE_LINK=${DASHBOARD_SHARE_LINK}"
  echo "NEXT_STEPS=Start dashboard, then open ${DASHBOARD_SHARE_LINK}"
fi
echo "CHECKED_BLOCKS=${START_BLOCK}->latest"
