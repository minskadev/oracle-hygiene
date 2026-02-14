# Deployment (Foundry)

This repo includes deploy scripts for:

* Local / Anvil: `script/DeployOracleRegistryLocal.s.sol`
* Testnet: `script/DeployOracleRegistryTestnet.s.sol`
* Receiver (local / anvil): `script/DeployOracleRegistryReceiverLocal.s.sol`
* Receiver (testnet): `script/DeployOracleRegistryReceiverTestnet.s.sol`
* Local CRE forwarder shim: `script/DeployMockCREForwarderLocal.s.sol`

`OracleRegistry` scripts set constructor `initialReporters`.
`OracleRegistryReceiver` scripts deploy the CRE receiver and can optionally allowlist it as a reporter in `OracleRegistry`.
`MockCREForwarder` is only for local Anvil simulation with CRE CLI.

---

## Environment Variables

Quick start:

```bash
cp .env.example .env
source .env
```

### Shared

* `CRE_ETH_PRIVATE_KEY` (required for CRE simulate/deploy with broadcasts)
  * Used by CRE CLI for transaction signing
  * Must be 64 hex chars (32 bytes), no `0x` prefix
  * For local Anvil, you can reuse account #0 private key
* `INITIAL_REPORTERS` (optional)
  * Comma-separated reporter addresses, e.g.
  * `0x1111111111111111111111111111111111111111,0x2222222222222222222222222222222222222222`
  * If omitted, scripts default to `[deployer]`
* `ORACLE_REGISTRY_ADDRESS` (required for receiver scripts)
  * Deployed `OracleRegistry` address
* `RECEIVER_TRUSTED_CALLER` (optional for receiver scripts)
  * Address allowed to call `onReport` on the receiver
  * Use `0x0000000000000000000000000000000000000000` to allow any caller
* `ALLOWLIST_RECEIVER` (optional for receiver scripts)
  * `true` by default
  * If true, receiver script calls `OracleRegistry.setReporter(receiver, true)`

### Local / Anvil script

* `LOCAL_PRIVATE_KEY` (optional)
  * Deployer private key for local chain
  * Defaults to Anvil account #0 private key if omitted
* `LOCAL_RPC_URL` (optional for command convenience)
  * Defaults to `http://127.0.0.1:8545`

### Testnet script

* `TESTNET_PRIVATE_KEY` (required)
  * Deployer private key used by the script broadcast
* `TESTNET_RPC_URL` (required for command)
  * RPC URL passed to `forge script`
* `ETHERSCAN_API_KEY` (optional)
  * Required only when using `--verify`

---

## Local / Anvil Deployment

Start Anvil:

```bash
anvil
```

Load env file:

```bash
cp .env.example .env
source .env
```

Deploy:

```bash
forge script script/DeployOracleRegistryLocal.s.sol:DeployOracleRegistryLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

Example with explicit reporters:

```bash
export INITIAL_REPORTERS=0x1111111111111111111111111111111111111111
forge script script/DeployOracleRegistryLocal.s.sol:DeployOracleRegistryLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

Deploy receiver and allowlist it:

```bash
export ORACLE_REGISTRY_ADDRESS=0xYOUR_ORACLE_REGISTRY
# Use 0x000...000 to allow any caller.
export RECEIVER_TRUSTED_CALLER=0x0000000000000000000000000000000000000000
export ALLOWLIST_RECEIVER=true

forge script script/DeployOracleRegistryReceiverLocal.s.sol:DeployOracleRegistryReceiverLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

Deploy local CRE forwarder shim:

```bash
forge script script/DeployMockCREForwarderLocal.s.sol:DeployMockCREForwarderLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

Use the deployed receiver address as CRE `reportReceiverAddress`.
Use the deployed `MockCREForwarder` address as `forwarder` in `cre/project.yaml`.

### Local Quickstart (Registry + Receiver + Forwarder)

Run in order:

1. Start Anvil:

```bash
anvil
```

2. Deploy `OracleRegistry`:

```bash
forge script script/DeployOracleRegistryLocal.s.sol:DeployOracleRegistryLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

3. Deploy local `MockCREForwarder`:

```bash
forge script script/DeployMockCREForwarderLocal.s.sol:DeployMockCREForwarderLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

4. Set deploy vars:

```bash
export ORACLE_REGISTRY_ADDRESS=0xYOUR_DEPLOYED_ORACLE_REGISTRY
export MOCK_CRE_FORWARDER_ADDRESS=0xYOUR_DEPLOYED_MOCK_FORWARDER
export RECEIVER_TRUSTED_CALLER="$MOCK_CRE_FORWARDER_ADDRESS"
export ALLOWLIST_RECEIVER=true
```

5. Deploy `OracleRegistryReceiver` and allowlist it:

```bash
forge script script/DeployOracleRegistryReceiverLocal.s.sol:DeployOracleRegistryReceiverLocal \
  --rpc-url "${LOCAL_RPC_URL:-http://127.0.0.1:8545}" \
  --broadcast
```

6. Set CRE config:
   * `evm.registryAddress` = deployed `OracleRegistry` address
   * `evm.reportReceiverAddress` = deployed `OracleRegistryReceiver` address
   * `notifications.slack.webhookSecretId` = `ORACLE_HYGIENE_SLACK_WEBHOOK_URL`
   * `cre/secrets.yaml` must include `ORACLE_HYGIENE_SLACK_WEBHOOK_URL` incoming webhook value
   * `cre/project.yaml` `staging-settings.experimental-chains[0].forwarder` = `$MOCK_CRE_FORWARDER_ADDRESS`
   * keep `findings` and schedule as needed

7. Run CRE simulate:

```bash
cd cre
cre -e .env -T staging-settings workflow simulate ./oracle-hygiene-scan \
  --broadcast \
  --non-interactive \
  --trigger-index 0
```

---

## Testnet Deployment

Set environment variables:

```bash
export TESTNET_PRIVATE_KEY=0xYOUR_PRIVATE_KEY
export TESTNET_RPC_URL=https://your-testnet-rpc
export INITIAL_REPORTERS=0x1111111111111111111111111111111111111111
```

Deploy:

```bash
forge script script/DeployOracleRegistryTestnet.s.sol:DeployOracleRegistryTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast
```

Deploy + verify (optional):

```bash
forge script script/DeployOracleRegistryTestnet.s.sol:DeployOracleRegistryTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast \
  --verify \
  --etherscan-api-key "$ETHERSCAN_API_KEY"
```

Deploy receiver on testnet:

```bash
export ORACLE_REGISTRY_ADDRESS=0xYOUR_ORACLE_REGISTRY
export RECEIVER_TRUSTED_CALLER=0x0000000000000000000000000000000000000000
export ALLOWLIST_RECEIVER=true

forge script script/DeployOracleRegistryReceiverTestnet.s.sol:DeployOracleRegistryReceiverTestnet \
  --rpc-url "$TESTNET_RPC_URL" \
  --broadcast
```

Use your network's real CRE forwarder address in `cre/project.yaml` for testnet/prod targets.
