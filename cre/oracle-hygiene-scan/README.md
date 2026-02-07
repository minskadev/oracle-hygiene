# Oracle Hygiene Scan (CRE Workflow)

This CRE workflow is a basic POC that submits oracle compliance findings
to `OracleRegistry` on each cron tick.

It calls:

* `reportCompliant(address protocol, bytes32 oracleRef)`, or
* `reportNonCompliant(address protocol, bytes32 oracleRef, string reason)`

based on static `findings` in config.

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
  "findings": [
    {
      "protocolAddress": "0x...",
      "feedAddress": "0x...",
      "status": "NON_COMPLIANT",
      "reason": "DEPRECATED_FEED"
    },
    {
      "protocolAddress": "0x...",
      "oracleRef": "0x...64 hex chars...",
      "status": "COMPLIANT"
    }
  ]
}
```

Notes:

* Each finding must provide either `oracleRef` or `feedAddress`.
* If `feedAddress` is provided, workflow converts it to `oracleRef` by left-padding to bytes32.
* `reason` is required for `NON_COMPLIANT`.
* `reportReceiverAddress` should be your deployed `OracleRegistryReceiver` address.
* `cre/project.yaml` must point `staging-settings.experimental-chains[].forwarder` to a CRE forwarder contract.
* For local Anvil simulation in this repo, use deployed `MockCREForwarder`.
