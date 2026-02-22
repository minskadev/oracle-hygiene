# oracle-hygiene

`oracle-hygiene` is a CRE-powered monitoring system that detects risky Chainlink feed usage (deprecated feeds and heartbeat freshness violations) and emits onchain compliance signals.

## What It Checks

- Deprecated feed matches from Chainlink's deprecating-feeds page (HTTP live lookup).
- Optional deterministic demo overrides from `cre/data/feeds/demoDeprecationOverrides.json`.
- Heartbeat freshness from `latestRoundData().updatedAt` vs `cre/data/feeds/heartbeats/<chainId>.json`.

Findings are written through `OracleRegistryReceiver` into `OracleRegistry` as `COMPLIANT` / `NON_COMPLIANT` reports.

## Local Quickstart

Prerequisites (`PATH`):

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

Install repo/workflow dependencies from a clean clone:

```bash
git submodule update --init --recursive
(cd cre/oracle-hygiene-scan && bun install)
```

Run the full local demo from a clean clone:

```bash
./scripts/demo-local.sh
```

The script deploys the local stack, runs CRE scan/reporting, optionally replays incident-trigger handling, optionally applies heartbeat remediation, and prints a stable proof block.

## Sepolia Quickstart

Ensure `.env` and `cre/.env` are populated, including:

- `TESTNET_RPC_URL`
- `TESTNET_PRIVATE_KEY`
- `ORACLE_REGISTRY_OWNER_PRIVATE_KEY` (if owner differs from deployer)
- `CRE_ETH_PRIVATE_KEY` in `cre/.env` (64 hex chars, no `0x`)

Run end-to-end Sepolia deploy + config sync + CRE execution + optional remediation replay:

```bash
./scripts/demo-sepolia.sh
```

Useful toggles:

- `DEMO_RUN_REMEDIATION_REPLAY=false`
- `DEMO_RUN_INCIDENT_TRIGGER=false`
- `DEMO_START_DASHBOARD=false`

## Dashboard

`apps/dashboard` reads `OracleStatusUpdated` events from `OracleRegistry`.

```bash
cd apps/dashboard
cp .env.example .env.local
bun install
bun run dev
```

Share-link format:

- Local: `http://localhost:3000/?network=local&protocol=0x...`
- Sepolia: `http://localhost:3000/?network=sepolia&protocol=0x...`

## Repository Layout

- `src/`, `script/`, `test/`: Solidity contracts and Foundry scripts/tests.
- `contracts/demo/`: deterministic demo targets and feeds.
- `cre/`: CRE workflow, feed metadata, and project settings.
- `apps/dashboard`: Next.js report viewer.
- `scripts/`: local and Sepolia orchestration scripts.
- `docs/`: architecture and runbooks.

## Documentation Index

- `docs/deployment.md`: local/Sepolia runbook and troubleshooting.
- `docs/sepolia-demo-lane.md`: shortest reproducible Sepolia path.
- `docs/architecture.md`: system design and data flow.
- `docs/context.md`: implementation scope and capabilities.
- `cre/oracle-hygiene-scan/README.md`: CRE workflow config and behavior.
- `deployments/README.md`: generated deployment artifact files.

## Troubleshooting

- `/usr/bin/env: 'bash\\r': No such file or directory`: your checkout has CRLF line endings in shell scripts. Re-normalize and rerun:
  ```bash
  perl -pi -e 's/\r$//' scripts/*.sh README.md docs/*.md
  ```
- `Source "forge-std/Script.sol" not found`: initialize submodules:
  ```bash
  git submodule update --init --recursive
  ```
- `error: Script not found "cre-compile"`: install workflow deps:
  ```bash
  (cd cre/oracle-hygiene-scan && bun install)
  ```
- `sh: 1: next: not found` while starting dashboard: reinstall dashboard deps:
  ```bash
  (cd apps/dashboard && bun install)
  ```
