# Sepolia Demo Lane

Status: blocked until Sepolia deployments are completed and verified.

This runbook is intentionally placeholder-only. Replace each value with real outputs from your deployment/CRE run.

## Required Artifacts

- `ORACLE_REGISTRY` address
- `ORACLE_REGISTRY_RECEIVER` address
- `DEMO_PROTOCOL` address (or real protocol target address)
- at least one `COMPLIANT` tx hash
- at least one `NON_COMPLIANT` tx hash
- Slack incoming webhook secret configured as `ORACLE_HYGIENE_SLACK_WEBHOOK_URL` in `cre/secrets.yaml`

## Fill-In Template

```bash
export TESTNET_RPC_URL=https://your-sepolia-rpc
export ORACLE_REGISTRY=0xYOUR_ORACLE_REGISTRY
export ORACLE_REGISTRY_RECEIVER=0xYOUR_ORACLE_REGISTRY_RECEIVER
export DEMO_PROTOCOL=0xYOUR_PROTOCOL_ADDRESS
```

Check reporter allowlist status for receiver:

```bash
cast call "$ORACLE_REGISTRY" "isReporter(address)(bool)" "$ORACLE_REGISTRY_RECEIVER" --rpc-url "$TESTNET_RPC_URL"
```

If the call returns `false`, allowlist receiver (owner key required):

```bash
cast send "$ORACLE_REGISTRY" "setReporter(address,bool)" "$ORACLE_REGISTRY_RECEIVER" true \
  --rpc-url "$TESTNET_RPC_URL" \
  --private-key "$ORACLE_REGISTRY_OWNER_PRIVATE_KEY"
```

Run CRE production workflow and capture tx hashes:

```bash
cd cre
cre -e .env -T production-settings workflow simulate ./oracle-hygiene-scan \
  --broadcast \
  --non-interactive \
  --trigger-index 0 | tee /tmp/cre-sepolia.log

grep -Eo 'txHash=0x[0-9a-fA-F]{64}' /tmp/cre-sepolia.log | sort -u
```

Confirm automated response path:

1. Verify a `NON_COMPLIANT` tx hash appears in `/tmp/cre-sepolia.log`.
2. Confirm a Slack alert was posted with `Network`, `Protocol`, `Oracle Ref`, `Reason`, and `Tx Hash`.
3. Ensure duplicate notifications are suppressed for repeated processing of the same `chainId:txHash:logIndex`.

## Dashboard Share Link Template

`http://localhost:3000/?network=sepolia&protocol=0xYOUR_PROTOCOL_ADDRESS`
