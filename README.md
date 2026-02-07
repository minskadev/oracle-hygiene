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
- Local/Anvil script: `script/DeployOracleRegistryLocal.s.sol`
- Testnet script: `script/DeployOracleRegistryTestnet.s.sol`
- Receiver local/anvil script: `script/DeployOracleRegistryReceiverLocal.s.sol`
- Receiver testnet script: `script/DeployOracleRegistryReceiverTestnet.s.sol`
- Local CRE forwarder shim: `script/DeployMockCREForwarderLocal.s.sol`
