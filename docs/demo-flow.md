# Demo Flow

## Goal
Demonstrate end-to-end detection and onchain signaling of unsafe oracle feed usage (including heartbeat staleness) with a repeatable runbook.

## Demo Day Commands

### Local one-command path

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

Checklist extraction:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|PHASE1_COMPLIANT_COUNT=|PHASE1_NON_COMPLIANT_COUNT=|REMEDIATION_REPLAY=|REMEDIATION_TX_HASH=|PHASE2_COMPLIANT_COUNT=|PHASE2_NON_COMPLIANT_COUNT=|HEARTBEAT_OK_COUNT_AFTER=|HEARTBEAT_EXCEEDED_COUNT_AFTER=|DEPRECATED_FEED_COUNT_AFTER=|REMEDIATION_STATUS_DELTA=|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
```

### Sepolia path

Use `docs/deployment.md` and run the Sepolia sequence.
Minimum artifacts to capture:

- `ORACLE_REGISTRY_ADDRESS`
- `ORACLE_REGISTRY_RECEIVER`
- at least one CRE submission `txHash`
- prefilled dashboard link: `http://localhost:3000/?network=sepolia&protocol=0x...`

## Presenter Talk Track (3-5 minutes)

1. Problem setup:
   Deprecated feeds and stale heartbeat feeds can remain in production protocols and create hidden risk.

2. Detection:
   CRE workflow scans configured `targets`, verifies aggregators, and classifies risk via heartbeat freshness.

3. Onchain signal:
   Workflow submits a report through `OracleRegistryReceiver` into `OracleRegistry`.

4. Remediation replay:
   Call out `REMEDIATION_TX_HASH` and `REMEDIATION_STATUS_DELTA` to show the deterministic before/after shift.

5. Verifiable evidence:
   Show `TX_HASH` output and corresponding dashboard rows for the same protocol.

6. Judge takeaway:
   The loop is automated, onchain, and reproducible from a clean clone.

## What Judges Should Notice

- Repeatability: one-command local runbook with deterministic checklist output.
- Auditability: tx hashes and onchain events prove what was reported.
- Transformation: explicit status delta proves the same monitored surface can move from failing to passing after remediation.
- Practicality: same flow works locally and on Sepolia with only config/env changes.
