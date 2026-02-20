# Oracle Hygiene Scan (CRE Workflow)

This workflow runs discovery, feed verification, status classification, and onchain report submission on each cron tick.
It can also auto-create or update GitHub incident issues when `OracleStatusUpdated` emits `NON_COMPLIANT`.

Flow:

1. Discover protocol/feed pairs from configured `targets` (`scanTargets`).
2. Optionally verify discovered feeds with `isChainlinkAggregator(...)` (`verifyFeeds`, default `true`).
3. Resolve feed status:
   - deprecated detection via `getFeedStatusFromHttp(chainId, feedAddress)` (live Chainlink + optional demo override)
   - heartbeat freshness via `getFeedStatus(chainId, feedAddress, { freshnessObservation })`
4. Skip `UNKNOWN` findings.
5. Optionally skip unchanged onchain state (idempotency read).
6. Submit `reportCompliant` / `reportNonCompliant` calldata via CRE report flow.
7. Optionally watch `OracleStatusUpdated` logs and create/update GitHub issues for `NON_COMPLIANT`.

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
    "github": {
      "enabled": true,
      "repository": "owner/repo",
      "tokenSecretId": "ORACLE_HYGIENE_GITHUB_TOKEN",
      "tokenSecretNamespace": "secretsNames",
      "labels": ["incident", "oracle-hygiene"],
      "assignee": "github-login",
      "commentOnRepeat": true,
      "issueTitlePrefix": "[Oracle Hygiene]",
      "routes": [
        {
          "protocolAddress": "0x1111111111111111111111111111111111111111",
          "repository": "team-a/oracle-incidents",
          "labels": ["incident", "protocol-a"],
          "assignee": "oncall-a"
        },
        {
          "protocolAddress": "0x2222222222222222222222222222222222222222",
          "repository": "team-b/oracle-incidents",
          "commentOnRepeat": false
        }
      ]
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

`evm.registryAddress` enables the event-trigger path for incident automation. Without it, the cron scanner still runs but no event-driven GitHub issue handling is attached.

## Adapter behavior

- `static`: emits configured `feeds` directly.
- `abi-getter`: probes zero-arg address getters:
  `priceFeed()`, `oracle()`, `feed()`, `aggregator()`, `chainlinkFeed()`, `getPriceFeed()`.
  If at least one zero-arg getter resolves, list-style reads are skipped to reduce chain-read usage.
  Otherwise it attempts list-style reads via `feedCount()` + `feeds(index)` (best effort, capped).
- `protocol` (`name: "demo"`): probes `getFeedCount()`/`feedCount()` and `getFeedAtIndex(index)`/`feeds(index)`.

## Classification behavior

- Chainlink deprecating-feeds live match (HTTP) -> `NON_COMPLIANT` (`DEPRECATED_FEED`, source=`http_live`)
- If no live match and demo overrides are enabled -> `NON_COMPLIANT`
  (`DEPRECATED_FEED`, source=`http_demo_override`, simulated demo data)
- Heartbeat check with freshness observation ->
  - `NON_COMPLIANT` (`HEARTBEAT_EXCEEDED`) when stale
  - `COMPLIANT` (`HEARTBEAT_OK`) when fresh
- No match -> `UNKNOWN` (`FEED_NOT_FOUND`)

`UNKNOWN` findings are logged and not submitted.

## Notes

- `verifyFeeds` defaults to `true`; set `false` only for deterministic demo targets that intentionally include non-contract or fake feed addresses.
- Demo deprecation overrides default to disabled. Enable with
  `ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED=true`
  for deterministic demo runs (the demo scripts set this automatically).
- Optional per-target override: `targets[].verifyFeeds` (boolean) overrides top-level `verifyFeeds`.
- Duplicate discovered pairs are removed by `(protocolAddress, feedAddress)`.
- Heartbeat metadata path: `cre/data/feeds/heartbeats/<chainId>.json`.
- Demo deprecation override metadata path: `cre/data/feeds/demoDeprecationOverrides.json`.
- Idempotency skip: submit is skipped when existing onchain report already matches status/reason.
- `cre/project.yaml` `staging-settings.experimental-chains[].forwarder` must point to a deployed forwarder (use `MockCREForwarder` for local Anvil runs).
- GitHub notifier dedupe key is based on `chainId + protocol + oracleRef + reasonCode`.
- Repeated events for an open incident key do not create a new issue; the workflow comments on the existing issue when `commentOnRepeat` is enabled (default `true`).
- Protocol-specific repo routing is supported via `notifications.github.routes[]`; route values override default GitHub settings for matching `protocolAddress`.
- If notifier config is omitted, environment variables are supported:
  - `ORACLE_HYGIENE_GITHUB_ENABLED`
  - `ORACLE_HYGIENE_GITHUB_REPO`
  - `ORACLE_HYGIENE_GITHUB_TOKEN` or `GITHUB_TOKEN`
  - `ORACLE_HYGIENE_GITHUB_LABELS` (comma-separated)
  - `ORACLE_HYGIENE_GITHUB_ASSIGNEE`
  - `ORACLE_HYGIENE_GITHUB_COMMENT_ON_REPEAT`
  - `ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_ID`
  - `ORACLE_HYGIENE_GITHUB_TOKEN_SECRET_NAMESPACE`
  - `ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_URL`
  - `ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_TIMEOUT_MS`
  - `ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_CACHE_TTL_MS`
  - `ORACLE_HYGIENE_CHAINLINK_DEPRECATIONS_LIVE_ENABLED`
  - `ORACLE_HYGIENE_CHAINLINK_DEMO_DEPRECATION_OVERRIDES_ENABLED`
