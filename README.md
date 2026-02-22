# oracle-hygiene

`oracle-hygiene` is a CRE-powered monitoring system that detects risky Chainlink feed usage (deprecated feeds and heartbeat freshness violations) and emits onchain compliance signals.

## What It Checks

- Deprecated feed matches from Chainlink's deprecating-feeds page (HTTP live lookup).
- Optional deterministic demo overrides from `cre/data/feeds/demoDeprecationOverrides.json`.
- Heartbeat freshness from `latestRoundData().updatedAt` vs `cre/data/feeds/heartbeats/<chainId>.json`.

Findings are written through `OracleRegistryReceiver` into `OracleRegistry` as `COMPLIANT` / `NON_COMPLIANT` reports.

## Local Quickstart

Run the full local demo from a clean clone:

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

The script deploys the local stack, runs CRE scan/reporting, optionally replays incident-trigger handling, optionally applies heartbeat remediation, and prints a stable proof block.

Extract proof lines only:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_SECONDS_BASE=|HEARTBEAT_SECONDS_EFFECTIVE=|CHAIN_TIME_DRIFT_SECONDS=|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|HEALTHY_FEED_SYNC_TX_HASH=|PHASE1_COMPLIANT_COUNT=|PHASE1_NON_COMPLIANT_COUNT=|REMEDIATION_REPLAY=|REMEDIATION_TX_HASH=|PHASE2_COMPLIANT_COUNT=|PHASE2_NON_COMPLIANT_COUNT=|HEARTBEAT_OK_COUNT_AFTER=|HEARTBEAT_EXCEEDED_COUNT_AFTER=|DEPRECATED_FEED_COUNT_AFTER=|REMEDIATION_STATUS_DELTA=|TX_HASH=|INCIDENT_TRIGGER_EXECUTED=|INCIDENT_TRIGGER_TX_HASH=|INCIDENT_TRIGGER_EVENT_INDEX=|INCIDENT_TRIGGER_RESULT=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
```

## Sepolia Quickstart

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
npm install
npm run dev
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
