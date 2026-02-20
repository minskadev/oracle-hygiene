# Architecture

## Overview

This project implements an oracle hygiene monitoring pipeline:

- off-chain discovery and classification in CRE
- on-chain signaling in `OracleRegistry`
- dashboard visibility from `OracleStatusUpdated` events

The system is intentionally split so feed discovery/classification can evolve without frequent Solidity changes.

## Components

### 1) CRE Scanner Workflow (`cre/oracle-hygiene-scan`)

Role: detect and normalize oracle hygiene risk per configured target.

Inputs:

- workflow config (`config.staging.json` / `config.production.json`)
- `targets[]` with `chainId`, `protocolAddress`, and adapter config
- heartbeat metadata (`cre/data/feeds/heartbeats/<chainId>.json`)
- demo deprecation overrides (`cre/data/feeds/demoDeprecationOverrides.json`)

Pipeline:

1. Discover candidate feeds from each target adapter.
2. Optionally verify candidate is a Chainlink-style aggregator (`verifyFeeds` default `true`).
3. Resolve feed status (`COMPLIANT` / `NON_COMPLIANT` / `UNKNOWN`) with reason code.
4. Skip `UNKNOWN`.
5. Optionally skip duplicate onchain state (idempotency read).
6. Submit calldata payload (`reportCompliant` / `reportNonCompliant`) through CRE report flow.

Supported adapters:

- `static`: configured feed list
- `abi-getter`: `priceFeed`, `oracle`, `feed`, `aggregator`, `chainlinkFeed`, `getPriceFeed`, plus optional `feedCount` + `feeds(index)`
- `protocol` + `name: "demo"`: `getFeedCount`/`feedCount` and `getFeedAtIndex`/`feeds(index)`

Status source behavior:

- Chainlink deprecating-feeds match -> `NON_COMPLIANT` (`DEPRECATED_FEED`)
- demo deprecation override (when enabled) -> `NON_COMPLIANT` (`DEPRECATED_FEED`)
- heartbeat exceeded -> `NON_COMPLIANT` (`HEARTBEAT_EXCEEDED`)
- heartbeat within threshold -> `COMPLIANT` (`HEARTBEAT_OK`)
- no match -> `UNKNOWN` (`FEED_NOT_FOUND`)

### 2) `OracleRegistry` (`src/OracleRegistry.sol`)

Role: canonical on-chain state and events for latest oracle hygiene findings.

Core storage:

```solidity
mapping(address => mapping(bytes32 => Report)) public reports;
```

`Report` fields:

- `status` (`UNKNOWN` / `COMPLIANT` / `NON_COMPLIANT`)
- `updatedAt`
- `reporter`
- `reason`

Write API:

```solidity
function reportCompliant(address protocol, bytes32 oracleRef) external;
function reportNonCompliant(address protocol, bytes32 oracleRef, string calldata reason) external;
```

Access control:

- owner-managed reporter allowlist via `setReporter` / `setReporters`
- only allowlisted reporters may submit

Event surface:

```solidity
OracleCompliant(protocol, oracleRef, reporter)
OracleNonCompliant(protocol, oracleRef, reporter, reason)
OracleStatusUpdated(protocol, oracleRef, status, reporter, reason)
```

### 3) `OracleRegistryReceiver` (`src/OracleRegistryReceiver.sol`)

Role: CRE receiver boundary for report forwarding.

- accepts `onReport(metadata, report)`
- optionally restricts caller to immutable `TRUSTED_CALLER`
- forwards raw report calldata to immutable `REGISTRY`

### 4) `MockCREForwarder` (`src/MockCREForwarder.sol`, local demo only)

Role: bridge CRE simulator wrapped report format to receiver calls during Anvil demos.

- recognizes CRE simulator selector `0x11289565`
- extracts payload selector and forwards to receiver
- supports deterministic local demo path in `scripts/demo-local.sh`

### 5) Dashboard (`apps/dashboard`)

Role: human-readable latest state per oracle reference.

- reads `OracleStatusUpdated` events for a protocol
- supports both legacy and extended event signatures
- resolves address-like `oracleRef` values back into feed addresses when possible

## Data Flow

```text
targets[] + adapters + metadata fixtures
        |
        v
CRE workflow discovery (scanTargets)
        |
        v
optional aggregator verification (decimals/latestRoundData)
        |
        v
status classification + reason code
        |
        v
(optional) idempotency read against OracleRegistry
        |
        v
CRE writeReport -> OracleRegistryReceiver.onReport(...)
        |
        v
OracleRegistry.reportCompliant/reportNonCompliant
        |
        v
OracleStatusUpdated events
        |
        v
Dashboard query + latest-row rendering
```

## Design Choices

- off-chain risk logic, on-chain minimal state transitions
- explicit reason strings for auditable classification
- idempotent submit path to avoid redundant writes
- deterministic local demo stack for reproducibility

## Extensibility

New checks can be added in the CRE layer (for example deviation thresholds, sequencer checks, source redundancy) while keeping the same on-chain interface and dashboard event contract.
