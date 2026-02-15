# oracle-hygiene

A CRE-powered monitoring system that detects risky Chainlink feed usage (deprecated feeds and heartbeat freshness violations) and emits onchain compliance signals.

**Problem:** Protocols accidentally use deprecated or unsafe Chainlink oracle feeds  
**Solution:** Automatically detect, flag, and emit onchain compliance signals  
**Demo:** One protocol -> detect stale+deprecated risk -> apply deterministic remediation -> verify onchain status delta + dashboard evidence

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
- `PHASE1_COMPLIANT_COUNT=...`
- `PHASE1_NON_COMPLIANT_COUNT=...`
- `REMEDIATION_REPLAY=true|false`
- `REMEDIATION_TX_HASH=...` (when replay enabled)
- `PHASE2_COMPLIANT_COUNT=...` (when replay enabled)
- `PHASE2_NON_COMPLIANT_COUNT=...` (when replay enabled)
- `REMEDIATION_STATUS_DELTA=...` (when replay enabled)
- `TX_HASH=...` (one or more)
- `DASHBOARD_URL=...`
- `DASHBOARD_SHARE_LINK=...`

Extract only checklist lines:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|PHASE1_COMPLIANT_COUNT=|PHASE1_NON_COMPLIANT_COUNT=|REMEDIATION_REPLAY=|REMEDIATION_TX_HASH=|PHASE2_COMPLIANT_COUNT=|PHASE2_NON_COMPLIANT_COUNT=|HEARTBEAT_OK_COUNT_AFTER=|HEARTBEAT_EXCEEDED_COUNT_AFTER=|DEPRECATED_FEED_COUNT_AFTER=|REMEDIATION_STATUS_DELTA=|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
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
