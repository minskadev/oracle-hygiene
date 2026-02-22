# Oracle Hygiene Monitor

## Overview

This project monitors protocol oracle integrations and publishes machine-readable compliance status onchain.

It is split into three layers:

- CRE workflow: discovery, verification, classification, and report submission.
- Onchain registry: latest status per `(protocol, oracleRef)`.
- Dashboard: read-side view over `OracleStatusUpdated` events.

## Implemented Checks

Current checks in production code:

1. Chainlink deprecating-feed match via HTTP lookup (`DEPRECATED_FEED`, `source=http_live`).
2. Optional demo deprecation override match (`DEPRECATED_FEED`, `source=http_demo_override`).
3. Heartbeat freshness from `latestRoundData().updatedAt` vs fixture heartbeat seconds, yielding `HEARTBEAT_OK` when fresh and `HEARTBEAT_EXCEEDED` when stale.

`UNKNOWN` findings (for example missing metadata) are logged and not submitted onchain.

## Onchain Contracts

### `OracleRegistry` (`src/OracleRegistry.sol`)

Stores the latest report per `(protocol, oracleRef)`:

```solidity
mapping(address => mapping(bytes32 => Report)) public reports;
```

Write API:

```solidity
reportCompliant(address protocol, bytes32 oracleRef)
reportNonCompliant(address protocol, bytes32 oracleRef, string reason)
```

Constraints:

- only allowlisted reporters may write
- `protocol != address(0)`
- `oracleRef != bytes32(0)`
- non-compliant reason must be non-empty

### `OracleRegistryReceiver` (`src/OracleRegistryReceiver.sol`)

CRE-facing receiver boundary that forwards report calldata to `OracleRegistry`.

- immutable `REGISTRY`
- immutable `TRUSTED_CALLER`
- when `TRUSTED_CALLER != address(0)`, only that caller may invoke `onReport`
- bubbles underlying revert data on failure

### `MockCREForwarder` (`src/MockCREForwarder.sol`)

Local-only helper for Anvil simulation.

- handles CRE simulator selector `0x11289565`
- extracts report payload from wrapped report bytes
- forwards to `receiver.onReport(metadata, payload)`

## CRE Workflow Behavior

Entrypoint: `cre/oracle-hygiene-scan/main.ts`

Per discovered protocol/feed pair:

1. Discover via adapter (`static`, `abi-getter`, or `protocol` with `name: "demo"`).
2. Optionally verify candidate feed as AggregatorV3 (`verifyFeeds`, default `true`; per-target override supported).
3. Classify status (deprecation checks first, then heartbeat checks).
4. Skip `UNKNOWN`.
5. Optionally skip duplicate submit by reading existing `reports(...)` from registry.
6. Submit via CRE report write to receiver.

If `evm.registryAddress` is configured, the workflow also installs a log-trigger handler for `OracleStatusUpdated` and can open/update GitHub incidents for `NON_COMPLIANT` events.

## Dashboard

`apps/dashboard` supports:

- latest status per oracleRef
- full report history mode
- v1 and v2 `OracleStatusUpdated` decoding
- fallback timestamp from block time when event payload has no `updatedAt`

## Demo Scripts

- Local end-to-end: `./scripts/demo-local.sh`
- Sepolia end-to-end: `./scripts/demo-sepolia.sh`

Both scripts print deterministic output keys for addresses, tx hashes, counts, and dashboard links.

## Scope

This repository is focused on monitoring and signaling. It does not perform exploit simulation or enforce onchain prevention logic.
