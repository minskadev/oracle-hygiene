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
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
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
   Deprecated feeds can remain in production protocols and create hidden risk.

2. Detection:
   CRE workflow scans configured `targets`, verifies aggregators, and classifies risk via heartbeat freshness.

3. Onchain signal:
   Workflow submits a report through `OracleRegistryReceiver` into `OracleRegistry`.

4. Verifiable evidence:
   Show `TX_HASH` output and corresponding dashboard rows for the same protocol.

5. Judge takeaway:
   The loop is automated, onchain, and reproducible from a clean clone.

## What Judges Should Notice

- Repeatability: one-command local runbook with deterministic checklist output.
- Auditability: tx hashes and onchain events prove what was reported.
- Practicality: same flow works locally and on Sepolia with only config/env changes.
