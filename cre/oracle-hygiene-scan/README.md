# Oracle Hygiene Scan (CRE Workflow)

This CRE workflow performs discovery + feed status resolution on each cron tick.

Flow:

1. Discover protocol/feed pairs from configured `targets` (`scanTargets`).
2. Verify each discovered candidate feed with `isChainlinkAggregator(...)` before status lookup.
3. Resolve each verified feed status via `getFeedStatus(chainId, feedAddress)`.
4. Submit onchain reports only for `NON_COMPLIANT` feeds via existing receiver/report flow.

`COMPLIANT` and `UNKNOWN` feeds are not submitted.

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
* Invalid addresses are skipped.
* Duplicate discovered pairs are removed by `(protocolAddress, feedAddress)`.
* Submission payload format is unchanged (`reportCompliant` / `reportNonCompliant` calldata).
* Optional idempotency read is applied before submit:
  if current onchain report is already `NON_COMPLIANT` with the same reason, submit is skipped.
* `cre/project.yaml` must point `staging-settings.experimental-chains[].forwarder` to a CRE forwarder contract.
* For local Anvil simulation in this repo, use deployed `MockCREForwarder`.
