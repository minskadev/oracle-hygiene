# Oracle Hygiene Scan (CRE Workflow)

This CRE workflow discovers protocol/feed pairs from configured targets on each cron tick.
It currently performs offchain discovery only and returns discovered feeds as JSON.

## Config shape

`config.staging.json` / `config.production.json`:

```json
{
  "schedule": "*/30 * * * * *",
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
* Invalid addresses are skipped.
* Duplicate discovered pairs are removed by `(protocolAddress, feedAddress)`.
* `reportReceiverAddress` and `gasLimit` remain in config for later submission tickets.
* `cre/project.yaml` must point `staging-settings.experimental-chains[].forwarder` to a CRE forwarder contract.
* For local Anvil simulation in this repo, use deployed `MockCREForwarder`.
