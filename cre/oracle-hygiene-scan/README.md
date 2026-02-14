# Oracle Hygiene Scan (CRE Workflow)

This workflow runs discovery, feed verification, status classification, and onchain report submission on each cron tick.

Flow:

1. Discover protocol/feed pairs from configured `targets` (`scanTargets`).
2. Optionally verify discovered feeds with `isChainlinkAggregator(...)` (`verifyFeeds`, default `true`).
3. Resolve feed status with `getFeedStatus(chainId, feedAddress, { freshnessObservation })`.
4. Skip `UNKNOWN` findings.
5. Optionally skip unchanged onchain state (idempotency read).
6. Submit `reportCompliant` / `reportNonCompliant` calldata via CRE report flow.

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
    },
    {
      "chainId": 11155111,
      "protocolAddress": "0x...",
      "adapter": {
        "type": "protocol",
        "name": "demo"
      }
    }
  ]
}
```

## Adapter behavior

- `static`: emits configured `feeds` directly.
- `abi-getter`: probes zero-arg address getters:
  `priceFeed()`, `oracle()`, `feed()`, `aggregator()`, `chainlinkFeed()`, `getPriceFeed()`.
  If at least one zero-arg getter resolves, list-style reads are skipped to reduce chain-read usage.
  Otherwise it attempts list-style reads via `feedCount()` + `feeds(index)` (best effort, capped).
- `protocol` (`name: "demo"`): probes `getFeedCount()`/`feedCount()` and `getFeedAtIndex(index)`/`feeds(index)`.

## Classification behavior

- Deprecated static list match -> `NON_COMPLIANT` (`DEPRECATED_FEED`) (highest precedence)
- Heartbeat check with freshness observation ->
  - `NON_COMPLIANT` (`HEARTBEAT_EXCEEDED`) when stale
  - `COMPLIANT` (`HEARTBEAT_OK`) when fresh
- Recommended static list match -> `COMPLIANT` (`RECOMMENDED_FEED`)
- No match -> `UNKNOWN` (`FEED_NOT_FOUND`)

`UNKNOWN` findings are logged and not submitted.

## Notes

- `verifyFeeds` defaults to `true`; set `false` only for deterministic demo targets that intentionally include non-contract or fake feed addresses.
- Optional per-target override: `targets[].verifyFeeds` (boolean) overrides top-level `verifyFeeds`.
- Duplicate discovered pairs are removed by `(protocolAddress, feedAddress)`.
- Heartbeat metadata path: `cre/data/feeds/heartbeats/<chainId>.json`.
- Idempotency skip: submit is skipped when existing onchain report already matches status/reason.
- `cre/project.yaml` `staging-settings.experimental-chains[].forwarder` must point to a deployed forwarder (use `MockCREForwarder` for local Anvil runs).
