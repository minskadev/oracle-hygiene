# Demo Flow

## Goal
Demonstrate end-to-end detection and onchain signaling of deprecated / unsafe oracle feed usage.

## Actors
- “Protocol” contract: represents a real integration that uses a specific feed
- Oracle scanner (CRE): checks feed status
- OracleRegistry contract: emits compliance events
- Dashboard or logs: displays results

## Demo Steps

### 1) Show the problem
- Open the protocol contract
- Highlight the feed address it uses
- Explain: “This feed is deprecated / not recommended (in the demo dataset)”

### 2) Run the CRE scan
- Run `cre` workflow with inputs (protocol address, chain)
- Workflow outputs: `NON_COMPLIANT`, the feed address, and reason

### 3) Write onchain signal
- The workflow calls `OracleRegistry.reportNonCompliant(...)`
- Show tx hash and emitted event:
  - `OracleNonCompliant(protocol, feed, reason)`

### 4) Show the dashboard/log view
- Display the protocol status
- Show the detected feed and reason
- Show time of detection and chain

## What judges should notice
- Monitoring is automated (CRE)
- Output is onchain (events + registry state)
- It’s composable: other systems can subscribe to alerts
- It’s practical: teams can point it at their protocol

## Stretch (only if time allows)
- Add “Compliant” state updates
- Add allowlist / reporter auth
- Add multi-chain support
- Add a second risk type (e.g., staleness / heartbeat mismatch)
