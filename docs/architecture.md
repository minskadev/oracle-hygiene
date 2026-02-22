# Architecture

## Overview

`oracle-hygiene` is split into three planes:

- off-chain monitoring and reporting in CRE (`cre/oracle-hygiene-scan`)
- on-chain state and event signaling in `OracleRegistry`
- read-side visibility in the dashboard (`apps/dashboard`)

This keeps fast-moving risk logic off-chain while preserving a stable on-chain status interface.

## Components

### 1) CRE workflow (`cre/oracle-hygiene-scan/main.ts`)

Role: discover feed usage, classify oracle hygiene status, and submit findings on a schedule.

Primary inputs:

- workflow config (`config.staging.json` / `config.production.json`)
- `targets[]` (`chainId`, `protocolAddress`, adapter settings, optional per-target `verifyFeeds`)
- heartbeat fixtures (`cre/data/feeds/heartbeats/<chainId>.json`)
- deprecation data (live Chainlink page + optional demo override fixture)

Cron pipeline:

1. Discover `(protocol, feed)` pairs via `scanTargets`.
2. Optionally verify candidates as Chainlink aggregators (`verifyFeeds`, default `true`).
3. Classify status and reason.
4. Skip `UNKNOWN` findings.
5. Optionally skip unchanged on-chain state (idempotency read via `reports(...)`).
6. Submit `reportCompliant` / `reportNonCompliant` through CRE `writeReport`.

Supported adapters:

- `static`: explicit list of feed addresses
- `abi-getter`: probe common getter names, then optional `feedCount` + `feeds(index)`
- `protocol` with `name: "demo"`: probe demo protocol list interfaces

Classification precedence:

1. invalid feed address -> `UNKNOWN` (`INVALID_FEED_ADDRESS`)
2. live deprecating feed match -> `NON_COMPLIANT` (`DEPRECATED_FEED`, source `http_live`)
3. demo override match (when enabled) -> `NON_COMPLIANT` (`DEPRECATED_FEED`, source `http_demo_override`)
4. heartbeat freshness with observation -> `HEARTBEAT_EXCEEDED` or `HEARTBEAT_OK`
5. no match -> `UNKNOWN` (`FEED_NOT_FOUND`)

### 2) Event-driven incident notifier (`cre/oracle-hygiene-scan/notifier.ts`)

Role: optional automation for `NON_COMPLIANT` incidents.

- enabled when `evm.registryAddress` is configured (adds an EVM log trigger for `OracleStatusUpdated`)
- ignores non-`NON_COMPLIANT` events
- de-dupes at event level (`chainId:txHash:logIndex`) and incident level (`chainId:protocol:oracleRef:reasonCode`)
- creates or updates GitHub issues (global config + optional per-protocol routes)

### 3) `OracleRegistry` (`src/OracleRegistry.sol`)

Role: canonical on-chain latest status per `(protocol, oracleRef)`.

Storage:

```solidity
mapping(address => mapping(bytes32 => Report)) public reports;
```

Write API:

```solidity
reportCompliant(address protocol, bytes32 oracleRef)
reportNonCompliant(address protocol, bytes32 oracleRef, string reason)
```

Constraints and access:

- only allowlisted reporters can write
- owner manages reporter allowlist (`setReporter` / `setReporters`)
- rejects zero `protocol`, zero `oracleRef`, and empty non-compliant reason

Events:

```solidity
OracleCompliant(...)
OracleNonCompliant(...)
OracleStatusUpdated(protocol, oracleRef, status, reporter, reason)
```

### 4) `OracleRegistryReceiver` (`src/OracleRegistryReceiver.sol`)

Role: CRE receiver boundary that forwards report payloads to `OracleRegistry`.

- entrypoint: `onReport(metadata, report)`
- optional caller gate with immutable `TRUSTED_CALLER`
- immutable `REGISTRY` target; forwards calldata and bubbles revert data

### 5) `MockCREForwarder` (`src/MockCREForwarder.sol`, local demo only)

Role: local adapter for CRE simulator-style wrapped reports.

- recognizes CRE simulator selector `0x11289565`
- extracts embedded registry payload selector
- forwards `onReport(metadata, payload)` to the receiver

### 6) Dashboard (`apps/dashboard`)

Role: query and present registry events per protocol.

- supports latest-view and full-history view
- parses both v1 and v2 `OracleStatusUpdated` signatures for compatibility
- derives `feedAddress` when `oracleRef` encodes an address
- falls back to block timestamp when event payload has no `updatedAt`

## Data Flow

Status reporting path:

```text
targets + adapters + metadata
        |
        v
scanTargets -> optional verifier -> classifier
        |
        v
skip UNKNOWN + optional idempotency read
        |
        v
CRE writeReport -> OracleRegistryReceiver.onReport
        |
        v
OracleRegistry report* -> OracleStatusUpdated
```

Read / incident path:

```text
OracleStatusUpdated
   |             |
   |             +--> CRE log trigger (optional) -> incident dedupe -> GitHub issue create/comment
   |
   +--> Dashboard fetch (latest or history) -> status table + summary
```

## Design Choices

- off-chain classification, on-chain status signaling
- explicit reason codes for auditability and incident routing
- idempotent submits to reduce redundant writes
- optional event-driven incidents without changing on-chain contract interfaces

## Extensibility

New checks and adapters can be added in CRE while keeping the same on-chain API (`reportCompliant` / `reportNonCompliant`) and event surface for consumers.
