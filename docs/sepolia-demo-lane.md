# Sepolia Demo Lane

This lane is the shortest reproducible path for running the demo on Sepolia.

## One-command deployment + handoff artifact

Preferred path:

```bash
./scripts/demo-sepolia.sh
```

This performs:

- Sepolia infra deploy + handoff artifact (`deployments/sepolia-handoff.env`)
- deterministic demo target deploy (`deployments/sepolia-demo-targets.env`)
- production config sync (`cre/oracle-hygiene-scan/config.production.json`)
- verification-first defaults (`verifyFeeds` remains enabled for all configured targets)
- phase-1 CRE broadcast with stale-heartbeat finding, onchain remediation (`setUpdatedAt`), then phase-2 replay verification

Equivalent manual path:

```bash
TESTNET_RPC_URL="https://your-sepolia-rpc" \
TESTNET_PRIVATE_KEY="0xYOUR_TESTNET_PRIVATE_KEY" \
ORACLE_REGISTRY_OWNER_PRIVATE_KEY="0xYOUR_OWNER_KEY_IF_NEEDED" \
./scripts/sepolia-deploy-and-handoff.sh
```

This writes the canonical artifact file:

- `deployments/sepolia-handoff.env`

Then sync runtime config:

```bash
SEPOLIA_PROTOCOL_TARGETS="0xYOUR_SEPOLIA_PROTOCOL" \
./scripts/update-production-config-from-handoff.sh
```

If you do not already have Sepolia protocol targets, deploy deterministic demo targets first:

```bash
./scripts/sepolia-deploy-demo-targets.sh
```

This writes `deployments/sepolia-demo-targets.env` with:

- one mixed protocol target (one compliant feed + one non-compliant stale-heartbeat feed)
- one `NON_COMPLIANT` protocol target (deprecation override feed from `demoDeprecationOverrides.json`)
- ready-to-use `SEPOLIA_PROTOCOL_TARGETS=...` and `SEPOLIA_PROTOCOL_ADAPTERS=...` output

## Prerequisites

- funded Sepolia deployer key
- `forge`, `cast`, `cre`, `bun`
- `cre/.env` with `CRE_ETH_PRIVATE_KEY` (64 hex chars, no `0x`)
- submodules initialized and CRE workflow deps installed:
  ```bash
  git submodule update --init --recursive
  (cd cre/oracle-hygiene-scan && bun install)
  ```

## 1) Export environment

```bash
export TESTNET_RPC_URL="https://your-sepolia-rpc"
export TESTNET_PRIVATE_KEY="0xYOUR_TESTNET_PRIVATE_KEY"
export ORACLE_REGISTRY_OWNER_PRIVATE_KEY="0xYOUR_OWNER_KEY_IF_NEEDED"
export CRE_ETH_PRIVATE_KEY="YOUR_64_HEX_PRIVATE_KEY_WITHOUT_0X"
```

## 2) Deploy `OracleRegistry`

```bash
forge script script/DeployOracleRegistryTestnet.s.sol:DeployOracleRegistryTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast | tee /tmp/oracle-registry-sepolia.log
```

```bash
export ORACLE_REGISTRY_ADDRESS="$(grep -Eo 'OracleRegistry deployed to 0x[0-9a-fA-F]{40}' /tmp/oracle-registry-sepolia.log | tail -n 1 | awk '{print $4}')"
echo "ORACLE_REGISTRY_ADDRESS=$ORACLE_REGISTRY_ADDRESS"
```

## 3) Deploy `OracleRegistryReceiver`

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

## 4) Verify reporter allowlist

```bash
cast call "$ORACLE_REGISTRY_ADDRESS" "isReporter(address)(bool)" "$ORACLE_REGISTRY_RECEIVER" --rpc-url "$TESTNET_RPC_URL"
```

If result is `false`:

```bash
cast send "$ORACLE_REGISTRY_ADDRESS" "setReporter(address,bool)" "$ORACLE_REGISTRY_RECEIVER" true \
  --rpc-url "$TESTNET_RPC_URL" \
  --private-key "$ORACLE_REGISTRY_OWNER_PRIVATE_KEY"
```

## 5) Set CRE production config

Edit `cre/oracle-hygiene-scan/config.production.json`:

- `evm.registryAddress` -> `$ORACLE_REGISTRY_ADDRESS`
- `evm.reportReceiverAddress` -> `$ORACLE_REGISTRY_RECEIVER`
- `targets[]` -> your Sepolia protocol target(s)
- keep target `chainId` as `11155111`

Or use the helper script:

```bash
SEPOLIA_PROTOCOL_TARGETS="0xTARGET_A,0xTARGET_B" \
SEPOLIA_PROTOCOL_ADAPTERS="protocol-demo,abi-getter" \
./scripts/update-production-config-from-handoff.sh
```

Example target:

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

Optional GitHub incident automation for NON_COMPLIANT events:

```bash
export ORACLE_HYGIENE_GITHUB_ENABLED=true
export ORACLE_HYGIENE_GITHUB_REPO="owner/repo"
export ORACLE_HYGIENE_GITHUB_TOKEN="ghp_xxx"
export ORACLE_HYGIENE_GITHUB_LABELS="incident,oracle-hygiene"
export ORACLE_HYGIENE_GITHUB_ASSIGNEE="github-login"
```

Or use a CRE secret token:

```bash
export ORACLE_HYGIENE_GITHUB_ENABLED=true
export ORACLE_HYGIENE_GITHUB_REPO="owner/repo"
export ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID="ORACLE_HYGIENE_GITHUB_TOKEN"
export ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE="secretsNames"
```

If different protocols should open issues in different repositories, set
`notifications.github.routes[]` in `cre/oracle-hygiene-scan/config.production.json`.

## 6) Run one CRE tick and collect tx hashes

```bash
cre -R ./cre -e ./cre/.env -T production-settings workflow simulate ./cre/oracle-hygiene-scan \
  --broadcast \
  --non-interactive \
  --trigger-index 0 | tee /tmp/oracle-hygiene-sepolia.log
```

```bash
grep -Eo 'txHash=0x[0-9a-fA-F]{64}' /tmp/oracle-hygiene-sepolia.log | sed 's/txHash=//' | sort -u
```

## 7) Build dashboard share link

Set `apps/dashboard/.env.local`:

- `NEXT_PUBLIC_SEPOLIA_RPC_URL=$TESTNET_RPC_URL`
- `NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY=$ORACLE_REGISTRY_ADDRESS`

Run dashboard:

```bash
cd apps/dashboard
bun install
bun run dev
```

Share link:

```bash
export DEMO_PROTOCOL=0xYOUR_SEPOLIA_PROTOCOL
echo "http://localhost:3000/?network=sepolia&protocol=$DEMO_PROTOCOL"
```

## Expected Artifacts

- `ORACLE_REGISTRY_ADDRESS`
- `ORACLE_REGISTRY_RECEIVER`
- one or more CRE report tx hashes
- one or more `DASHBOARD_SHARE_LINK_1..N` values for configured targets
