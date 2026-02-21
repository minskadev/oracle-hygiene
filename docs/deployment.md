# Deployment and Demo Runbook

This runbook is optimized for judge/demo day. It provides deterministic commands and checklist outputs for both local Anvil and Sepolia.

## Prerequisites

Required tools:

- `forge`
- `cast`
- `anvil`
- `cre`
- `npm`

Repo bootstrap:

```bash
cp .env.example .env
source .env
```

## Demo Day: Local (one command)

Run:

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

This command deploys the local stack, runs one CRE simulation tick, and prints checklist lines.

Show only checklist output:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|PHASE1_COMPLIANT_COUNT=|PHASE1_NON_COMPLIANT_COUNT=|REMEDIATION_REPLAY=|REMEDIATION_TX_HASH=|PHASE2_COMPLIANT_COUNT=|PHASE2_NON_COMPLIANT_COUNT=|HEARTBEAT_OK_COUNT_AFTER=|HEARTBEAT_EXCEEDED_COUNT_AFTER=|DEPRECATED_FEED_COUNT_AFTER=|REMEDIATION_STATUS_DELTA=|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
```

Expected values for judges:

- protocol address: `DEMO_PROTOCOL`
- registry address: `ORACLE_REGISTRY`
- receiver address: `ORACLE_REGISTRY_RECEIVER`
- heartbeat fixture feeds: `STALE_HEARTBEAT_FEED`, `HEALTHY_HEARTBEAT_FEED`
- heartbeat evidence counts: `HEARTBEAT_OK_COUNT`, `HEARTBEAT_EXCEEDED_COUNT`
- deprecated fixture feed: `DEPRECATED_FEED`
- deprecated evidence count: `DEPRECATED_FEED_COUNT`
- phase-1 summary counts: `PHASE1_COMPLIANT_COUNT`, `PHASE1_NON_COMPLIANT_COUNT`
- remediation replay evidence: `REMEDIATION_TX_HASH`, `REMEDIATION_STATUS_DELTA`
- phase-2 summary counts: `PHASE2_COMPLIANT_COUNT`, `PHASE2_NON_COMPLIANT_COUNT`
- tx hashes: one or more `TX_HASH=...`
- dashboard URL/share link: `DASHBOARD_URL`, `DASHBOARD_SHARE_LINK`

Optional: skip auto-starting dashboard.

```bash
DEMO_START_DASHBOARD=false ./scripts/demo-local.sh
```

## Demo Day: Sepolia

One-command path:

```bash
./scripts/demo-sepolia.sh
```

Default behavior is verification-first: all configured targets keep `verifyFeeds` enabled.
The script now runs a two-phase heartbeat demo by default:
- phase 1 includes a deterministic `HEARTBEAT_EXCEEDED` finding on the stale demo feed
- remediation updates stale feed `updatedAt` onchain
- phase 2 rerun verifies `HEARTBEAT_EXCEEDED_COUNT_AFTER=0`

Disable the remediation replay only if needed:

```bash
DEMO_RUN_REMEDIATION_REPLAY=false ./scripts/demo-sepolia.sh
```

Emergency-only fallback for target #2:

```bash
DEMO_SET_TARGET2_VERIFY_FALSE=true ./scripts/demo-sepolia.sh
```

Fast path (recommended): run the deployment + handoff script, then sync production config.

```bash
TESTNET_RPC_URL="https://your-sepolia-rpc" \
TESTNET_PRIVATE_KEY="0xYOUR_TESTNET_PRIVATE_KEY" \
ORACLE_REGISTRY_OWNER_PRIVATE_KEY="0xYOUR_OWNER_KEY_IF_NEEDED" \
./scripts/sepolia-deploy-and-handoff.sh

SEPOLIA_PROTOCOL_TARGETS="0xYOUR_SEPOLIA_PROTOCOL" \
./scripts/update-production-config-from-handoff.sh
```

If you need deterministic Sepolia demo targets (mixed compliant/non-compliant + non-compliant heartbeat), run:

```bash
./scripts/sepolia-deploy-demo-targets.sh
```

Then use the emitted `SEPOLIA_PROTOCOL_TARGETS=...` and `SEPOLIA_PROTOCOL_ADAPTERS=...` values with:

```bash
SEPOLIA_PROTOCOL_TARGETS="0xTARGET_A,0xTARGET_B" \
SEPOLIA_PROTOCOL_ADAPTERS="protocol-demo,abi-getter" \
./scripts/update-production-config-from-handoff.sh
```

Artifact output:

- `deployments/sepolia-handoff.env` (canonical addresses + tx hashes + links)

### 1) Export required variables

```bash
export TESTNET_RPC_URL="https://your-sepolia-rpc"
export TESTNET_PRIVATE_KEY="0xYOUR_TESTNET_PRIVATE_KEY"
export ORACLE_REGISTRY_OWNER_PRIVATE_KEY="0xYOUR_OWNER_KEY_IF_NEEDED"
export CRE_ETH_PRIVATE_KEY="YOUR_64_HEX_PRIVATE_KEY_WITHOUT_0X"
```

### 2) Deploy `OracleRegistry`

```bash
forge script script/DeployOracleRegistryTestnet.s.sol:DeployOracleRegistryTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast | tee /tmp/oracle-registry-sepolia.log
```

```bash
export ORACLE_REGISTRY_ADDRESS="$(grep -Eo 'OracleRegistry deployed to 0x[0-9a-fA-F]{40}' /tmp/oracle-registry-sepolia.log | tail -n 1 | awk '{print $4}')"
echo "ORACLE_REGISTRY_ADDRESS=$ORACLE_REGISTRY_ADDRESS"
```

### 3) Deploy `OracleRegistryReceiver` and allowlist it

```bash
export RECEIVER_TRUSTED_CALLER=0x0000000000000000000000000000000000000000
export ALLOWLIST_RECEIVER=true

forge script script/DeployOracleRegistryReceiverTestnet.s.sol:DeployOracleRegistryReceiverTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast | tee /tmp/oracle-receiver-sepolia.log
```

```bash
export ORACLE_REGISTRY_RECEIVER="$(grep -Eo 'OracleRegistryReceiver deployed to 0x[0-9a-fA-F]{40}' /tmp/oracle-receiver-sepolia.log | tail -n 1 | awk '{print $4}')"
echo "ORACLE_REGISTRY_RECEIVER=$ORACLE_REGISTRY_RECEIVER"
```

### 4) Verify receiver reporter access

```bash
cast call "$ORACLE_REGISTRY_ADDRESS" "isReporter(address)(bool)" "$ORACLE_REGISTRY_RECEIVER" --rpc-url "$TESTNET_RPC_URL"
```

If result is `false`, allowlist manually:

```bash
cast send "$ORACLE_REGISTRY_ADDRESS" "setReporter(address,bool)" "$ORACLE_REGISTRY_RECEIVER" true \
  --rpc-url "$TESTNET_RPC_URL" \
  --private-key "$ORACLE_REGISTRY_OWNER_PRIVATE_KEY"
```

### 5) Configure production workflow target(s)

Update `cre/oracle-hygiene-scan/config.production.json`:

- set `evm.registryAddress` to `$ORACLE_REGISTRY_ADDRESS`
- set `evm.reportReceiverAddress` to `$ORACLE_REGISTRY_RECEIVER`
- set `targets` to real Sepolia protocol address(es) for the demo
- keep `chainId` as `11155111`

Example target shape:

```json
{
  "chainId": 11155111,
  "protocolAddress": "0xYOUR_SEPOLIA_PROTOCOL",
  "label": "sepolia-demo-target",
  "adapter": {
    "type": "abi-getter"
  }
}
```

### 5.1) Optional: enable GitHub incident issues for NON_COMPLIANT events

Provide either env vars or CRE secrets before running the workflow:

```bash
export ORACLE_HYGIENE_GITHUB_ENABLED=true
export ORACLE_HYGIENE_GITHUB_REPO="owner/repo"
export ORACLE_HYGIENE_GITHUB_TOKEN="ghp_xxx"
export ORACLE_HYGIENE_GITHUB_LABELS="incident,oracle-hygiene"
export ORACLE_HYGIENE_GITHUB_ASSIGNEE="github-login"
```

Secret-based token (recommended for hosted runs):

```yaml
secretsNames:
  ORACLE_HYGIENE_GITHUB_TOKEN:
    - ghp_xxx
```

With secret token:

```bash
export ORACLE_HYGIENE_GITHUB_ENABLED=true
export ORACLE_HYGIENE_GITHUB_REPO="owner/repo"
export ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID="ORACLE_HYGIENE_GITHUB_TOKEN"
export ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE="secretsNames"
```

For protocol-specific repositories, configure `notifications.github.routes[]` in
`cre/oracle-hygiene-scan/config.production.json` with per-`protocolAddress` overrides.

### 6) Run CRE once and capture tx hashes

```bash
cre -R ./cre -e ./cre/.env -T production-settings workflow simulate ./cre/oracle-hygiene-scan \
  --broadcast \
  --non-interactive \
  --trigger-index 0 | tee /tmp/oracle-hygiene-sepolia.log
```

```bash
grep -Eo 'txHash=0x[0-9a-fA-F]{64}' /tmp/oracle-hygiene-sepolia.log | sed 's/txHash=//' | sort -u
```

### 7) Build dashboard share link

Set dashboard env in `apps/dashboard/.env.local`:

- `NEXT_PUBLIC_SEPOLIA_RPC_URL=$TESTNET_RPC_URL`
- `NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY=$ORACLE_REGISTRY_ADDRESS`

Then run dashboard:

```bash
cd apps/dashboard
npm install
npm run dev
```

Prefilled share-link format:

```bash
export DEMO_PROTOCOL=0xYOUR_SEPOLIA_PROTOCOL
echo "http://localhost:3000/?network=sepolia&protocol=$DEMO_PROTOCOL"
```

## Troubleshooting Checklist

- `No submission tx hashes found`: ensure `CRE_ETH_PRIVATE_KEY` is set and valid (64 hex chars, no `0x`) in `cre/.env`.
- `Missing ... in apps/dashboard/.env.local`: set required local/Sepolia RPC and registry env vars.
- Dashboard loads but no rows: confirm you loaded reports for the same protocol address used in workflow `targets`.
- Receiver not writing reports: confirm `isReporter(receiver)` returns `true` in `OracleRegistry`.
- Local run cannot find RPC: ensure Anvil is running at `http://127.0.0.1:8545` or use the default script startup path.
