# Oracle Hygiene & Compliance Monitor

## Project Overview

This project is an **Oracle Hygiene & Compliance Monitoring system** built for the **Chainlink Hackathon (Risk & Compliance / CRE category)**.

The goal is to make **oracle risk observable, machine-readable, and enforceable** by detecting unsafe oracle usage (starting with deprecated Chainlink feeds) and surfacing that risk **on-chain and off-chain**.

This is a monitoring and signaling system — not an oracle replacement and not an auditing framework.

---

## Current Onchain Registry (Implemented)

The onchain contract is `OracleRegistry` in `src/OracleRegistry.sol`.

It stores the latest report per `(protocol, oracleRef)`:

```solidity
mapping(address => mapping(bytes32 => Report)) public reports;
```

Where:

```solidity
struct Report {
  RiskStatus status;   // UNKNOWN, COMPLIANT, NON_COMPLIANT
  uint64 updatedAt;    // block timestamp when report was written
  address reporter;    // allowlisted reporter that submitted
  string reason;       // reason string, used for non-compliance
}
```

Write functions used by CRE:

```solidity
reportCompliant(address protocol, bytes32 oracleRef)
reportNonCompliant(address protocol, bytes32 oracleRef, string reason)
```

Event surface:

```solidity
OracleCompliant(protocol, oracleRef, reporter)
OracleNonCompliant(protocol, oracleRef, reporter, reason)
OracleStatusUpdated(protocol, oracleRef, status, reporter, reason)
```

`oracleRef` is a `bytes32` key. For feeds represented as addresses, the helper conversion is:

```solidity
bytes32(uint256(uint160(feedAddress)))
```

The contract uses owner-managed reporter allowlisting and validates:

* `protocol != address(0)`
* `oracleRef != bytes32(0)`
* `reason` is non-empty for non-compliant reports

---

## Problem Statement

Many on-chain protocols unknowingly use:

* Deprecated Chainlink price feeds
* Legacy feeds that are no longer recommended
* Incorrect feed addresses for a given chain

These issues introduce silent risk that:

* Is not visible on-chain
* Is hard for governance or users to detect
* Often only surfaces after an incident

This project addresses that gap by providing **oracle hygiene monitoring** with **automated compliance signaling**.

---

## Core Concept: Oracle Hygiene

**Oracle hygiene** describes whether a protocol is using oracles that are:

* Supported and recommended
* Correct for the target chain
* Not deprecated or sunset

### Initial MVP scope

The MVP focuses narrowly on:

* Detecting **deprecated or non-recommended Chainlink feeds**

Future extensions (explicitly not required for MVP):

* Heartbeat validation
* Staleness checks
* Deviation threshold analysis
* Feed liveness monitoring

---

## Intended Outcomes

The system should:

* Detect oracle hygiene issues automatically
* Emit standardized **on-chain events** when issues are found
* Maintain a **per (protocol, oracleRef) report registry**
* Provide a **human-readable dashboard or report**

This enables:

* Protocol governance awareness
* Third-party monitoring and alerting
* Safer DeFi infrastructure

---

## Usage Modes

### Mode 1: Protocol-direct (optional)

* Protocol owners submit their contract address and chain
* The system inspects oracle usage and reports compliance

### Mode 2: Aggregator / watchdog (MVP default)

* The system tracks a list of known protocols
* Periodically scans them
* Flags issues publicly

The MVP may implement **aggregator mode only**.

---

## Why This Is More Than an API Check

While oracle metadata may be retrieved via APIs or static mappings, the value lies in:

* Normalizing oracle risk signals
* Emitting **on-chain compliance events**
* Making oracle hygiene visible to smart contracts, governance, and monitoring tools

This directly aligns with the hackathon focus on:

* Monitoring
* Safeguards
* Automated controls
* Predefined responses

---

## Chainlink CRE Usage

Chainlink Runtime Environment (CRE) is used to:

* Run oracle hygiene checks
* Schedule or trigger monitoring workflows
* Submit results to on-chain contracts

CRE is the **automation layer**, not just a task runner.

---

## Smart Contract Constraints

Smart contracts should:

* Be minimal and auditable
* Focus on signaling and registry state
* Avoid unnecessary complexity

Solidity version: `^0.8.x`

---

## Non-goals (Out of Scope)

* Price manipulation detection
* Economic exploit modeling
* Custom oracle networks
* Full protocol auditing

This project is **monitoring and signaling**, not prevention.

---

## Hackathon Deliverables

* Oracle compliance registry smart contract
* Standardized compliance events
* CRE workflow(s)
* Example monitored protocol(s)
* Simple dashboard or CLI report
* Demo showing detection → on-chain signal → report
