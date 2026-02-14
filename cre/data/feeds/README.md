# Feed Status Data

Feed status files are chain-specific JSON files at:

`data/feeds/<chainId>.json`

Feed heartbeat metadata is chain-specific at:

`data/feeds/heartbeats/<chainId>.json`

Schema:

```json
{
  "deprecated": [
    {
      "address": "0x...",
      "reason": "Human-readable deprecation reason"
    }
  ],
  "recommended": [
    {
      "address": "0x...",
      "reason": "Optional recommendation note"
    }
  ]
}
```

Notes:

* Address matching is case-insensitive.
* `deprecated` entries resolve to `NON_COMPLIANT`.
* `recommended` entries resolve to `COMPLIANT`.
* Missing matches resolve to `UNKNOWN`.
* Heartbeat metadata is used by the scan workflow to emit `HEARTBEAT_OK` /
  `HEARTBEAT_EXCEEDED` reason codes from onchain `latestRoundData().updatedAt`.
