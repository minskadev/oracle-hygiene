# Submission Assets Checklist

Use this checklist right before hackathon submission so your evidence is complete and reproducible.

## 1) Capture local demo log

```bash
./scripts/demo-local.sh | tee /tmp/oracle-hygiene-demo-local.log
```

## 2) Extract proof block

```bash
grep -E '^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT=|HEARTBEAT_EXCEEDED_COUNT=|DEPRECATED_FEED_COUNT=|PHASE1_COMPLIANT_COUNT=|PHASE1_NON_COMPLIANT_COUNT=|REMEDIATION_REPLAY=|REMEDIATION_TX_HASH=|PHASE2_COMPLIANT_COUNT=|PHASE2_NON_COMPLIANT_COUNT=|HEARTBEAT_OK_COUNT_AFTER=|HEARTBEAT_EXCEEDED_COUNT_AFTER=|DEPRECATED_FEED_COUNT_AFTER=|REMEDIATION_STATUS_DELTA=|TX_HASH=|DASHBOARD_URL=|DASHBOARD_SHARE_LINK=|CHECKED_BLOCKS=)' /tmp/oracle-hygiene-demo-local.log | tee /tmp/oracle-hygiene-proof-block.txt
```

Expected in output:
- one `DEMO_PROTOCOL`
- one `ORACLE_REGISTRY`
- one `ORACLE_REGISTRY_RECEIVER`
- one `MOCK_CRE_FORWARDER`
- one `STALE_HEARTBEAT_FEED`
- one `HEALTHY_HEARTBEAT_FEED`
- one `DEPRECATED_FEED`
- `HEARTBEAT_OK_COUNT` >= 1
- `HEARTBEAT_EXCEEDED_COUNT` >= 1
- `DEPRECATED_FEED_COUNT` >= 1
- `REMEDIATION_REPLAY=true`
- one `REMEDIATION_TX_HASH`
- `PHASE2_NON_COMPLIANT_COUNT` < `PHASE1_NON_COMPLIANT_COUNT`
- `PHASE2_COMPLIANT_COUNT` > `PHASE1_COMPLIANT_COUNT`
- `HEARTBEAT_EXCEEDED_COUNT_AFTER=0`
- two or more `TX_HASH=` lines
- one `DASHBOARD_SHARE_LINK`

## 3) Capture dashboard evidence

1. Open `DASHBOARD_SHARE_LINK`.
2. Click `Load reports`.
3. Capture a screenshot showing the same `DEMO_PROTOCOL` with both:
   - at least one `COMPLIANT` row
   - at least one `NON_COMPLIANT` row

## 4) Save transaction evidence

Create a compact artifact file from proof output:

```bash
awk -F= '/^(DEMO_PROTOCOL|ORACLE_REGISTRY|ORACLE_REGISTRY_RECEIVER|MOCK_CRE_FORWARDER|STALE_HEARTBEAT_FEED|HEALTHY_HEARTBEAT_FEED|DEPRECATED_FEED|HEARTBEAT_OK_COUNT|HEARTBEAT_EXCEEDED_COUNT|DEPRECATED_FEED_COUNT|PHASE1_COMPLIANT_COUNT|PHASE1_NON_COMPLIANT_COUNT|REMEDIATION_REPLAY|REMEDIATION_TX_HASH|PHASE2_COMPLIANT_COUNT|PHASE2_NON_COMPLIANT_COUNT|HEARTBEAT_OK_COUNT_AFTER|HEARTBEAT_EXCEEDED_COUNT_AFTER|DEPRECATED_FEED_COUNT_AFTER|REMEDIATION_STATUS_DELTA|TX_HASH|DASHBOARD_SHARE_LINK|CHECKED_BLOCKS)/ {print}' /tmp/oracle-hygiene-proof-block.txt > /tmp/oracle-hygiene-submission-artifacts.txt
```

## 5) Record short demo video (3-5 min)

Suggested structure:
1. Problem statement (30s)
2. Run `./scripts/demo-local.sh` (60-90s)
3. Show proof block + initial risk evidence (30-45s)
4. Show remediation tx + delta (`REMEDIATION_STATUS_DELTA`) (45-60s)
5. Show dashboard rows after replay (60-90s)
6. Explain why onchain signal + CRE automation matters (30-45s)

## 6) Final bundle to submit

- `/tmp/oracle-hygiene-demo-local.log`
- `/tmp/oracle-hygiene-proof-block.txt`
- `/tmp/oracle-hygiene-submission-artifacts.txt`
- dashboard screenshot (COMPLIANT + NON_COMPLIANT visible)
- demo video link/file
