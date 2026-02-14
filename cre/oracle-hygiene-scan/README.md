# Oracle Hygiene Scan (CRE Workflow)

This CRE workflow performs discovery + feed status resolution on each cron tick, and sends automated alerts for onchain `NON_COMPLIANT` events.

Flow:

1. Discover protocol/feed pairs from configured `targets` (`scanTargets`).
2. Verify each discovered candidate feed with `isChainlinkAggregator(...)` before status lookup.
3. Resolve each verified feed status via `getFeedStatus(chainId, feedAddress)`.
4. Submit onchain reports for both `COMPLIANT` and `NON_COMPLIANT` feeds via existing receiver/report flow.
5. Watch `OracleStatusUpdated` events and send Slack webhook alerts for `status=NON_COMPLIANT` (deduped by `chainId:txHash:logIndex`).

`UNKNOWN` feeds are logged and skipped.

## Config shape

`config.staging.json` / `config.production.json`:

```json
{
  "schedule": "*/30 * * * * *",
  "verifyFeeds": true,
  "evm": {
    "chainSelectorName": "ethereum-testnet-sepolia",
    "isTestnet": true,
    "registryAddress": "0x...",
    "reportReceiverAddress": "0x...",
    "gasLimit": "800000"
  },
  "notifications": {
    "slack": {
      "enabled": true,
      "webhookSecretId": "ORACLE_HYGIENE_SLACK_WEBHOOK_URL",
      "webhookSecretNamespace": "secretsNames"
    }
  },
  "targets": [
    {
      "chainId": 11155111,
      "protocolAddress": "0x...",
      "label": "optional-label",
      "adapter": {
        "type": "static",
        "feeds": ["0x...", "0x..."]
      }
    },
    {
      "chainId": 11155111,
      "protocolAddress": "0x...",
      "adapter": {
        "type": "abi-getter"
      }
    }
  ]
}
```

## Slack alert setup

Required secret for automated alerts:

```yaml
secretsNames:
  ORACLE_HYGIENE_SLACK_WEBHOOK_URL:
    - https://hooks.slack.com/services/T00000000/B00000000/XXXXXXXXXXXXXXXXXXXXXXXX
```

Alert payload includes:

* chain/network
* protocol
* oracle ref
* reason
* tx hash
* explorer URL (when available)
* dedupe key (`chainId:txHash:logIndex`)

Notes:

* `static` adapter emits configured `feeds` directly.
* `abi-getter` adapter attempts these zero-arg address getters (best effort):
  `priceFeed()`, `oracle()`, `feed()`, `aggregator()`, `getPriceFeed()`, `chainlinkFeed()`.
* `verifyFeeds` defaults to `true`; set `false` only for deterministic local demos that use a fake feed address.
* Invalid addresses are skipped.
* Duplicate discovered pairs are removed by `(protocolAddress, feedAddress)`.
* Submission payload format is unchanged (`reportCompliant` / `reportNonCompliant` calldata).
* Optional idempotency read is applied before submit:
  if current onchain report already matches the finding (`COMPLIANT`, or `NON_COMPLIANT` with same reason), submit is skipped.
* Runtime logs include per-candidate discovery, verification result, classification (`status`, `reason`, `source`), skip reasons, and tx hash.
* For supported testnets, tx logs include an explorer URL.
* Notifications are sent via Slack incoming webhook when `notifications.slack` is configured.
* Non-compliant event notifications are deduped by `chainId:txHash:logIndex` in-memory cache.
* `cre/project.yaml` must point `staging-settings.experimental-chains[].forwarder` to a CRE forwarder contract.
* For local Anvil simulation in this repo, use deployed `MockCREForwarder`.
