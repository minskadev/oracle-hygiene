# Oracle Hygiene & Compliance Monitor

## Project Overview

This project is an **oracle hygiene monitoring system** built for the Chainlink Hackathon (Risk & Compliance / CRE track).

It detects risky oracle usage patterns for configured protocol targets and publishes machine-readable findings onchain through `OracleRegistry`.

Current implemented checks:

- deprecated / non-recommended feeds (static list)
- heartbeat freshness vs `latestRoundData().updatedAt` (heartbeat metadata)

## Onchain Contracts (Implemented)

### `OracleRegistry` (`src/OracleRegistry.sol`)

Stores the latest report per `(protocol, oracleRef)`:

```solidity
mapping(address => mapping(bytes32 => Report)) public reports;
```

Report shape:

```solidity
enum RiskStatus {
  UNKNOWN,
  COMPLIANT,
  NON_COMPLIANT
}

struct Report {
  RiskStatus status;
  uint64 updatedAt;
  address reporter;
  string reason;
}
```

Writer functions:

```solidity
reportCompliant(address protocol, bytes32 oracleRef)
reportNonCompliant(address protocol, bytes32 oracleRef, string reason)
```

Admin/access functions:

```solidity
setReporter(address reporter, bool isAllowed)
setReporters(address[] calldata reporters, bool isAllowed)
transferOwnership(address newOwner)
```

Events:

```solidity
OracleCompliant(protocol, oracleRef, reporter)
OracleNonCompliant(protocol, oracleRef, reporter, reason)
OracleStatusUpdated(protocol, oracleRef, status, reporter, reason)
ReporterUpdated(reporter, isAllowed)
OwnershipTransferred(previousOwner, newOwner)
```

Guards:

- only allowlisted reporters can submit reports
- `protocol != address(0)`
- `oracleRef != bytes32(0)`
- non-compliant `reason` must be non-empty

`oracleRef` for feed addresses uses:

```solidity
bytes32(uint256(uint160(feedAddress)))
```

### `OracleRegistryReceiver` (`src/OracleRegistryReceiver.sol`)

`IReceiver` implementation that forwards CRE report calldata to `OracleRegistry`.

Behavior:

- `REGISTRY` is immutable and must be non-zero
- `TRUSTED_CALLER` is immutable
- if `TRUSTED_CALLER != address(0)`, only that caller may invoke `onReport`
- forwarded call bubbles original revert data on failure

### `MockCREForwarder` (`src/MockCREForwarder.sol`)

Local-only helper used in Anvil demo simulation.

Behavior:

- emulates CRE simulator entry selector `0x11289565`
- extracts report payload (`reportCompliant` / `reportNonCompliant`) from wrapped report bytes
- forwards `onReport(metadata, payload)` to the configured receiver

## CRE Workflow (Implemented)

Primary workflow entrypoint: `cre/oracle-hygiene-scan/main.ts`

Per target, workflow executes:

1. Feed discovery (`scanTargets`) using one adapter:
- `static`: explicit feed list
- `abi-getter`: probes zero-arg getters (`priceFeed`, `oracle`, `feed`, `aggregator`, `chainlinkFeed`, `getPriceFeed`) and optional list pattern (`feedCount` + `feeds(index)`)
- `protocol` with `name: "demo"`: probes `getFeedCount`/`feedCount` + `getFeedAtIndex`/`feeds(index)`
2. Optional feed verification (`verifyFeeds`, default `true`) with aggregator checks:
- `decimals()` in sane range
- `latestRoundData()` shape + `updatedAt > 0` + `answeredInRound >= roundId`
3. Status resolution (`getFeedStatus`) using static + heartbeat metadata.
4. Submit matching calldata via CRE report -> `OracleRegistryReceiver`.

`UNKNOWN` classifications are logged and skipped on submit.

### Status resolution precedence

Implemented precedence in `cre/oracle-hygiene-scan/feedStatus/source.ts`:

1. Invalid address -> `UNKNOWN` (`INVALID_FEED_ADDRESS`)
2. Static deprecated match -> `NON_COMPLIANT` (`DEPRECATED_FEED`)
3. Heartbeat metadata + freshness observation ->
- `NON_COMPLIANT` (`HEARTBEAT_EXCEEDED`) when age > heartbeat
- `COMPLIANT` (`HEARTBEAT_OK`) when age <= heartbeat
4. Static recommended match -> `COMPLIANT` (`RECOMMENDED_FEED`)
5. Otherwise -> `UNKNOWN` (`FEED_NOT_FOUND`)

Deprecated static matches intentionally take precedence over heartbeat results.

### Idempotency behavior

Before submit, workflow tries to read existing onchain report (`reports(protocol, oracleRef)`) and skips submit when finding is unchanged:

- existing `COMPLIANT` and new `COMPLIANT`
- existing `NON_COMPLIANT` with same `reason`

## Dashboard

`apps/dashboard` loads the latest `OracleStatusUpdated` event per `(protocol, oracleRef)` and displays:

- status label (`UNKNOWN`, `COMPLIANT`, `NON_COMPLIANT`)
- reporter
- reason
- inferred feed address when `oracleRef` is address-derived
- update timestamp (event `updatedAt` when present, otherwise block timestamp)

## Local Demo Path

`./scripts/demo-local.sh` performs a deterministic end-to-end demo:

- starts Anvil if needed
- deploys `OracleRegistry`, `OracleRegistryReceiver`, `MockCREForwarder`, `DemoLendingProtocol`, and heartbeat fixture feeds
- patches staging CRE config and heartbeat fixture data
- runs one CRE simulation tick with broadcast
- validates expected evidence (`HEARTBEAT_OK`, `HEARTBEAT_EXCEEDED`, `DEPRECATED_FEED`)
- prints a checklist block and optional dashboard link

## Scope Notes

Implemented scope is monitoring + signaling, not prevention. The system does not replace oracle infrastructure and does not perform economic exploit analysis.
