# Feed Status Data

Feed status files are chain-specific JSON files at:

`data/feeds/<chainId>.json`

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
