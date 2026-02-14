# oracle-hygiene

A CRE-powered monitoring system that detects risky Chainlink feed usage (deprecated feeds and heartbeat freshness violations) and emits onchain compliance signals.

**Problem:** Protocols accidentally use deprecated or unsafe Chainlink oracle feeds  
**Solution:** Automatically detect, flag, and emit onchain compliance signals  
**Demo:** One protocol -> one stale heartbeat feed + one deprecated feed + one healthy feed -> onchain + dashboard alert

## Demo Day Quickstart

Run the full local demo from a clean clone:

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

The command prints a stable checklist block:

- `DEMO_PROTOCOL=...`
- `ORACLE_REGISTRY=...`
- `ORACLE_REGISTRY_RECEIVER=...`
- `MOCK_CRE_FORWARDER=...`
- `STALE_HEARTBEAT_FEED=...`
- `HEALTHY_HEARTBEAT_FEED=...`
- `DEPRECATED_FEED=...`
- `HEARTBEAT_OK_COUNT=...`
- `HEARTBEAT_EXCEEDED_COUNT=...`
- `DEPRECATED_FEED_COUNT=...`
- `TX_HASH=...` (one or more)
- `DASHBOARD_URL=...`
- `DASHBOARD_SHARE_LINK=...`

Extract only checklist lines:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
```

For Sepolia and full troubleshooting, use `docs/deployment.md` and `docs/sepolia-demo-lane.md`.
For judge talk track and walkthrough timing, use `docs/judging-notes.md` and `docs/demo-flow.md`.
For submission artifact capture, use `docs/submission-assets.md`.

Sepolia deploy handoff scripts:

- `./scripts/demo-sepolia.sh`
- `./scripts/sepolia-deploy-and-handoff.sh`
- `./scripts/sepolia-deploy-demo-targets.sh`
- `./scripts/update-production-config-from-handoff.sh`

## Repo Structure

- `src/`, `script/`, `test/` - Solidity contracts and deploy scripts (Foundry)
- `cre/` - CRE workflows for oracle hygiene monitoring
- `apps/dashboard` - Next.js dashboard for viewing `OracleStatusUpdated` events
- `docs/` - runbooks, judging notes, architecture, and demo flow

## Dashboard

`apps/dashboard` reads `OracleStatusUpdated` events from `OracleRegistry`.

Run manually:

```bash
cd apps/dashboard
cp .env.example .env.local
npm install
npm run dev
```

Share-link format:

- Local: `http://localhost:3000/?network=local&protocol=0x...`
- Sepolia: `http://localhost:3000/?network=sepolia&protocol=0x...`
