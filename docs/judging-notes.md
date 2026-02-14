# Judging Notes

## One-liner
A CRE-powered oracle hygiene monitor that detects deprecated/unsafe Chainlink feed usage and writes machine-readable compliance signals onchain.

## Judge Runbook (3-5 minutes)

1. Run the one-command local demo:

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

2. Show the checklist output for judges:

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log
```

3. Open `DASHBOARD_SHARE_LINK` and click `Load reports`.

4. Point to at least one `TX_HASH` and verify the report row appears for `DEMO_PROTOCOL`.

## What it does

- Scans configured workflow `targets` to discover protocol feed usage.
- Classifies each feed as `COMPLIANT`, `NON_COMPLIANT`, or `UNKNOWN`.
- Submits onchain reports through `OracleRegistryReceiver` into `OracleRegistry`.
- Emits `OracleStatusUpdated` for dashboard/indexer consumption.

## Why it matters
Protocols often ship and forget oracle integrations. This creates hidden risk when feeds are deprecated or no longer recommended. Oracle Hygiene turns that into visible, auditable state.

## Why CRE

- Scheduled and repeatable scans.
- Standardized cross-chain reporting flow.
- Easy handoff from detection -> onchain signal -> dashboard view.

## Repo pointers

- `docs/deployment.md` for local + Sepolia runbook and troubleshooting.
- `docs/demo-flow.md` for presenter talk track.
- `src/OracleRegistry.sol` for onchain report storage/events.
- `src/OracleRegistryReceiver.sol` for CRE report receiver.
- `cre/oracle-hygiene-scan/main.ts` for workflow logic.
- `apps/dashboard` for report visualization.

## Demo success criteria

- Workflow run produces at least one non-compliance report tx.
- `OracleRegistry` has an updated report for the demo protocol.
- Dashboard can load and display that report from chain events.
