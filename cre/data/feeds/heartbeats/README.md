# Feed Heartbeat Data

Feed heartbeat files are chain-specific JSON files at:

`data/feeds/heartbeats/<chainId>.json`

Schema:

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

Notes:

* Address matching is case-insensitive.
* If heartbeat metadata exists and `latestRoundData.updatedAt` age exceeds `heartbeatSeconds`,
  the feed is classified as `NON_COMPLIANT` with reason code `HEARTBEAT_EXCEEDED`.
* If heartbeat metadata exists and age is within threshold, the feed is classified as `COMPLIANT`
  with reason code `HEARTBEAT_OK`.
