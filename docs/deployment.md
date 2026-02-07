# Deployment (Foundry)

This repo includes two deploy scripts for `OracleRegistry`:

* Local / Anvil: `script/DeployOracleRegistryLocal.s.sol`
* Testnet: `script/DeployOracleRegistryTestnet.s.sol`

Both scripts deploy `OracleRegistry` and set constructor `initialReporters`.

---

## Environment Variables

Quick start:

```bash
cp .env.example .env
source .env
```

### Shared

* `INITIAL_REPORTERS` (optional)
  * Comma-separated reporter addresses, e.g.
  * `0x1111111111111111111111111111111111111111,0x2222222222222222222222222222222222222222`
  * If omitted, scripts default to `[deployer]`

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
