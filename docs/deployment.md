# Deployment and Demo Runbook

This runbook is aligned to the current scripts and workflow behavior in this repository.

## Prerequisites

Required tools:

- `forge`
- `cast`
- `anvil`
- `cre`
- `bun`
- `node`

Bootstrap env files:

```bash
cp .env.example .env
cp cre/.env.example cre/.env
```

Initialize submodules and install CRE workflow dependencies:

```bash
git submodule update --init --recursive
(cd cre/oracle-hygiene-scan && bun install)
```

Load shared variables:

```bash
source .env
```

For Sepolia runs, ensure at least:

- `TESTNET_RPC_URL`
- `TESTNET_PRIVATE_KEY`
- `ORACLE_REGISTRY_OWNER_PRIVATE_KEY` (if owner differs from deployer)
- `cre/.env` contains `CRE_ETH_PRIVATE_KEY` (64 hex chars, no `0x`)

## Local End-to-End

Run:

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

This performs:

- local stack deploy (`OracleRegistry`, `OracleRegistryReceiver`, `MockCREForwarder`, demo protocol, heartbeat feeds)
- staging config + heartbeat fixture patching
- phase-1 CRE run
- optional incident-trigger replay (`trigger-index=1`)
- optional remediation replay + phase-2 CRE run
- optional dashboard startup

Extract deterministic proof lines:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_SECONDS_BASE=|HEARTBEAT_SECONDS_EFFECTIVE=|CHAIN_TIME_DRIFT_SECONDS=|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|HEALTHY_FEED_SYNC_TX_HASH=|PHASE1_COMPLIANT_COUNT=|PHASE1_NON_COMPLIANT_COUNT=|REMEDIATION_REPLAY=|REMEDIATION_TX_HASH=|PHASE2_COMPLIANT_COUNT=|PHASE2_NON_COMPLIANT_COUNT=|HEARTBEAT_OK_COUNT_AFTER=|HEARTBEAT_EXCEEDED_COUNT_AFTER=|DEPRECATED_FEED_COUNT_AFTER=|REMEDIATION_STATUS_DELTA=|TX_HASH=|INCIDENT_TRIGGER_EXECUTED=|INCIDENT_TRIGGER_TX_HASH=|INCIDENT_TRIGGER_EVENT_INDEX=|INCIDENT_TRIGGER_RESULT=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
```

Common local toggles:

```bash
DEMO_START_DASHBOARD=false ./scripts/demo-local.sh
DEMO_RUN_REMEDIATION_REPLAY=false ./scripts/demo-local.sh
DEMO_RUN_INCIDENT_TRIGGER=false ./scripts/demo-local.sh
DEMO_DEPRECATION_OVERRIDES_ENABLED=false ./scripts/demo-local.sh
DEMO_KEEP_ANVIL_RUNNING=false ./scripts/demo-local.sh
```

## Sepolia End-to-End (One Command)

Run:

```bash
./scripts/demo-sepolia.sh | tee /tmp/oracle-hygiene-sepolia.log
```

This orchestration script performs:

- infrastructure deploy + handoff artifact (`deployments/sepolia-handoff.env`)
- deterministic demo target deploy (`deployments/sepolia-demo-targets.env`)
- production config sync (`cre/oracle-hygiene-scan/config.production.json`)
- phase-1 CRE run with expected heartbeat/deprecation evidence
- optional incident-trigger replay
- optional stale-feed remediation + phase-2 CRE rerun
- optional dashboard startup and per-target share-link output

Key output fields include:

- registry/receiver addresses
- `SEPOLIA_PROTOCOL_TARGETS`
- `DASHBOARD_SHARE_LINK_1..N`
- `CRE_SMOKE_TX_HASH`
- phase-1/phase-2 counters and `REMEDIATION_STATUS_DELTA`
- `INCIDENT_TRIGGER_*`

Common Sepolia toggles:

```bash
DEMO_RUN_REMEDIATION_REPLAY=false ./scripts/demo-sepolia.sh
DEMO_RUN_INCIDENT_TRIGGER=false ./scripts/demo-sepolia.sh
DEMO_START_DASHBOARD=false ./scripts/demo-sepolia.sh
```

## Sepolia Script-by-Script Path

If you prefer explicit control:

### 1) Deploy registry + receiver and write handoff artifact

```bash
./scripts/sepolia-deploy-and-handoff.sh
```

Output artifact:

- `deployments/sepolia-handoff.env`

### 2) Deploy deterministic Sepolia demo targets

```bash
./scripts/sepolia-deploy-demo-targets.sh
```

Output artifact:

- `deployments/sepolia-demo-targets.env`

### 3) Sync CRE production config

```bash
SEPOLIA_PROTOCOL_TARGETS="0xTARGET_A,0xTARGET_B" \
SEPOLIA_PROTOCOL_ADAPTERS="protocol-demo,abi-getter" \
./scripts/update-production-config-from-handoff.sh
```

### 4) Run one production CRE tick

```bash
cre -R ./cre -e ./cre/.env -T production-settings workflow simulate ./cre/oracle-hygiene-scan \
  --broadcast \
  --non-interactive \
  --trigger-index 0 | tee /tmp/oracle-hygiene-sepolia.log
```

Extract tx hashes:

```bash
grep -Eo 'txHash=0x[0-9a-fA-F]{64}' /tmp/oracle-hygiene-sepolia.log | sed 's/txHash=//' | sort -u
```

## Dashboard

Set `apps/dashboard/.env.local` and run:

```bash
cd apps/dashboard
cp .env.example .env.local
bun install
bun run dev
```

For Sepolia, set:

- `NEXT_PUBLIC_SEPOLIA_RPC_URL`
- `NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY`
- recommended: `NEXT_PUBLIC_SEPOLIA_START_BLOCK`

Share links:

- local: `http://localhost:3000/?network=local&protocol=0x...`
- sepolia: `http://localhost:3000/?network=sepolia&protocol=0x...`

## Troubleshooting

- `/usr/bin/env: 'bash\r': No such file or directory`: scripts were checked out with CRLF line endings. Re-normalize and rerun:
  ```bash
  perl -pi -e 's/\r$//' scripts/*.sh README.md docs/*.md
  ```
- `Source "forge-std/Script.sol" not found`: initialize submodules:
  ```bash
  git submodule update --init --recursive
  ```
- `error: Script not found "cre-compile"`: install workflow dependencies:
  ```bash
  (cd cre/oracle-hygiene-scan && bun install)
  ```
- `sh: 1: next: not found` while starting dashboard: reinstall dashboard dependencies:
  ```bash
  (cd apps/dashboard && bun install)
  ```
- `No report tx hashes found`: verify `CRE_ETH_PRIVATE_KEY` in `cre/.env` is valid (64 hex chars, no `0x`).
- Receiver not writing: verify `isReporter(receiver)` on `OracleRegistry` returns `true`.
- Missing dashboard env vars: check `apps/dashboard/.env.local` keys for selected network.
- Dashboard empty: confirm protocol address matches workflow target and query network.
- Sepolia script reports target parsing/config errors: inspect `deployments/sepolia-demo-targets.env` and `deployments/sepolia-handoff.env`.
