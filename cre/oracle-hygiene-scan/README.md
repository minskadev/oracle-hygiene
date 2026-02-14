# Oracle Hygiene Scan (CRE Workflow)

This CRE workflow performs discovery + feed status resolution on each cron tick.

Flow:

1. Discover protocol/feed pairs from configured `targets` (`scanTargets`).
2. Verify each discovered candidate feed with `isChainlinkAggregator(...)` before status lookup.
3. Resolve each verified feed status via
   `getFeedStatus(chainId, feedAddress, { freshnessObservation })`.
4. Submit onchain reports for both `COMPLIANT` and `NON_COMPLIANT` feeds via existing receiver/report flow.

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
    "reportReceiverAddress": "0x...",
    "gasLimit": "800000"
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

Notes:

* `static` adapter emits configured `feeds` directly.
* `abi-getter` adapter attempts these zero-arg address getters (best effort):
  `priceFeed()`, `oracle()`, `feed()`, `aggregator()`, `getPriceFeed()`, `chainlinkFeed()`.
* `verifyFeeds` defaults to `true`; set `false` only for deterministic local demos that use a fake feed address.
* Optional per-target override: `targets[].verifyFeeds` (boolean) overrides top-level `verifyFeeds` for that target.
* Invalid addresses are skipped.
* Duplicate discovered pairs are removed by `(protocolAddress, feedAddress)`.
* Staleness uses per-feed heartbeat metadata from `cre/data/feeds/heartbeats/<chainId>.json`.
* `latestRoundData().updatedAt` age is compared against `heartbeatSeconds`.
* Non-compliance reasons are explicit codes, including `DEPRECATED_FEED` and `HEARTBEAT_EXCEEDED`.
* Submission payload format is unchanged (`reportCompliant` / `reportNonCompliant` calldata).
* Optional idempotency read is applied before submit:
  if current onchain report already matches the finding (`COMPLIANT`, or `NON_COMPLIANT` with same reason), submit is skipped.
* Runtime logs include per-candidate discovery, verification result, classification (`status`, `reason`, `source`), skip reasons, and tx hash.
* For supported testnets, tx logs include an explorer URL.
* `cre/project.yaml` must point `staging-settings.experimental-chains[].forwarder` to a CRE forwarder contract.
* For local Anvil simulation in this repo, use deployed `MockCREForwarder`.
