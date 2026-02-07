# Demo Flow

## Goal
Demonstrate end-to-end detection and onchain signaling of deprecated / unsafe oracle feed usage.

## Actors
- “Protocol” contract: represents a real integration that uses a specific feed
- Oracle scanner (CRE): checks feed status
- OracleRegistry contract: stores latest report per `(protocol, oracleRef)` and emits events
- Dashboard or logs: displays results

## Demo Steps

### 1) Show the problem
- Open the protocol contract
- Highlight the feed address it uses
- Explain: “This feed is deprecated / not recommended (in the demo dataset)”
- Show how feed address maps to `oracleRef` (`bytes32(uint256(uint160(feed)))`)

### 2) Run the CRE scan
- Run `cre` workflow with inputs (protocol address, chain)
- Workflow outputs: `NON_COMPLIANT`, `oracleRef`, and reason

### 3) Write onchain signal
- The workflow calls `OracleRegistry.reportNonCompliant(protocol, oracleRef, reason)`
- Show tx hash and emitted event:
  - `OracleNonCompliant(protocol, oracleRef, reporter, reason)`

### 4) Show the dashboard/log view
- Display the report for `(protocol, oracleRef)`
- Show status, reason, reporter, and `updatedAt`
- Show time of detection and chain

## What judges should notice
- Monitoring is automated (CRE)
- Output is onchain (events + registry state)
- It’s composable: other systems can subscribe to alerts
- It’s practical: teams can point it at their protocol

## Stretch (only if time allows)
- Add multi-chain support
- Add a second risk type (e.g., staleness / heartbeat mismatch)
- Add automated notifications from indexed events
