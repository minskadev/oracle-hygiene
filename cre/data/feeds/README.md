# Feed Status Data

Feed heartbeat metadata is chain-specific at:

`data/feeds/heartbeats/<chainId>.json`

Demo deprecation overrides are chain-specific in:

`data/feeds/demoDeprecationOverrides.json`

Heartbeat schema:

```json
{
  "heartbeats": [
    {
      "address": "0x...",
      "heartbeatSeconds": 3600
    }
  ]
}
```

Demo deprecation override schema:

```json
{
  "11155111": [
    {
      "address": "0x...",
      "reason": "Demo override (simulated): deterministic NON_COMPLIANT fixture"
    }
  ]
}
```

Notes:

* Address matching is case-insensitive.
* Heartbeat metadata is used by the scan workflow to emit `HEARTBEAT_OK` /
  `HEARTBEAT_EXCEEDED` reason codes from onchain `latestRoundData().updatedAt`.
* Runtime deprecation precedence is: Chainlink live deprecations (HTTP) first,
  then optional demo override entries in `demoDeprecationOverrides.json`.
