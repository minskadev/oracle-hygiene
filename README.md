# oracle-hygiene

A CRE-powered monitoring system that detects deprecated or unsafe
Chainlink oracle feed usage and emits onchain compliance signals.

**Problem:** Protocols accidentally use deprecated or unsafe Chainlink oracle feeds  
**Solution:** Automatically detect, flag, and emit onchain compliance signals  
**Demo:** One protocol → one deprecated feed → onchain + dashboard alert

## Repo Structure

- `src/`, `script/`, `test/` – Solidity contracts (Foundry)
- `cre/` – CRE workflows for oracle hygiene monitoring
- `docs/` – problem statement, architecture, and demo flow

## Deployment

- Foundry deploy scripts are documented in `docs/deployment.md`
- Sepolia demo lane artifacts/commands are documented in `docs/sepolia-demo-lane.md`
- Local/Anvil script: `script/DeployOracleRegistryLocal.s.sol`
- Testnet script: `script/DeployOracleRegistryTestnet.s.sol`
- Receiver local/anvil script: `script/DeployOracleRegistryReceiverLocal.s.sol`
- Receiver testnet script: `script/DeployOracleRegistryReceiverTestnet.s.sol`
- Local CRE forwarder shim: `script/DeployMockCREForwarderLocal.s.sol`

## Dashboard (C1)

`apps/dashboard` is a minimal Next.js dashboard that reads `OracleStatusUpdated` events from `OracleRegistry`.

Run locally:

```bash
cd apps/dashboard
cp .env.example .env.local
# Set NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY to your deployed local registry address
npm install
npm run dev
```

Manual check:

1. Start local Anvil and deploy `OracleRegistry`.
2. Emit at least one `OracleStatusUpdated` event for a protocol.
3. Open the dashboard, enter protocol address, click `Load reports`, and verify rows render.
