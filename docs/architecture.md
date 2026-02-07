# Architecture

## Overview

This project implements an **oracle hygiene monitoring system** that continuously scans on-chain protocols for oracle usage, validates those feeds against known metadata (e.g. deprecated / not recommended), and emits **on-chain compliance signals** when violations are detected.

The architecture is intentionally lightweight, modular, and hackathon-appropriate, while remaining extensible for future oracle health checks.

---

## Components

### 1) Oracle Scanner (CRE Workflow)

**Role:** Off-chain detection and normalization of oracle hygiene risk.

* **Inputs**:

  * Protocol contract address
  * Chain ID
* **Responsibilities**:

  * Discover which Chainlink feeds a protocol uses (via known interface patterns, ABI inspection, or configured mappings)
  * Check each feed against a **feed status source** (recommended / deprecated / unknown)
  * Normalize findings into a structured compliance result
* **Outputs**:

  * Compliance status (`COMPLIANT`, `NON_COMPLIANT`, `UNKNOWN`)
  * One or more issues with explicit reasons

Example output:

```json
{
  "protocol": "0xProtocol",
  "chainId": 1,
  "status": "NON_COMPLIANT",
  "issues": [
    {
      "feed": "0xFeed",
      "reason": "DEPRECATED_FEED"
    }
  ]
}
```

The scanner is implemented as a **Chainlink CRE workflow**, acting as the automation and coordination layer rather than a simple cron job.

---

### 2) Oracle Registry (Smart Contract)

**Role:** On-chain signaling and per-oracle report registry.

* Receives reports from a trusted scanner / reporter
* Stores the latest oracle hygiene status per `(protocol, oracleRef)`
* Emits standardized events that are indexable and composable

Example state:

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

mapping(address => mapping(bytes32 => Report)) public reports;
```

Example events:

```solidity
event OracleCompliant(
  address indexed protocol,
  bytes32 indexed oracleRef,
  address indexed reporter
);

event OracleNonCompliant(
  address indexed protocol,
  bytes32 indexed oracleRef,
  address indexed reporter,
  string reason
);

event OracleStatusUpdated(
  address indexed protocol,
  bytes32 indexed oracleRef,
  RiskStatus status,
  address indexed reporter,
  string reason
);
```

Example write API:

```solidity
function reportCompliant(address protocol, bytes32 oracleRef) external;
function reportNonCompliant(address protocol, bytes32 oracleRef, string calldata reason) external;
function addrToOracleRef(address feed) public pure returns (bytes32);
```

**Design notes:**

* Minimal logic on-chain
* No oracle validation performed in Solidity
* Access controlled to an allowlisted reporter set by owner
* Input guards for `protocol != address(0)` and `oracleRef != bytes32(0)`

---

### 3) Dashboard / Reporting Layer (Optional but Demo-Friendly)

**Role:** Human-readable visibility into oracle hygiene.

* Displays a protocol’s detected feeds and compliance status
* Indexes historical alerts via on-chain events
* Provides shareable views suitable for hackathon judges

**Data sources:**

* Indexed on-chain events
* (Optional) cached off-chain scan results

The dashboard may be implemented as:

* A lightweight React app, or
* A static / CLI-based report for MVP

---

## Data Flow

```
Protocol Address + Feed Address
      ↓
CRE Workflow: oracle_scanner
      ↓
Feed status check (recommended / deprecated / unknown)
      ↓
Feed Address normalized to oracleRef (bytes32)
      ↓
OracleRegistry.reportCompliant(protocol, oracleRef)
or
OracleRegistry.reportNonCompliant(protocol, oracleRef, reason)
      ↓
On-chain event emitted (OracleCompliant / OracleNonCompliant / OracleStatusUpdated)
      ↓
Dashboard indexes events and displays findings
```

---

## Key Design Choices

* **CRE-first automation**: CRE coordinates monitoring, validation, and reporting
* **On-chain events as the primary signal** for composability and transparency
* **Separation of concerns**: off-chain detection, on-chain signaling, off-chain visualization
* **Start simple**:

  * One chain
  * One example protocol
  * One deprecated feed scenario

---

## Extensibility

The architecture is designed so new oracle checks can be added as independent modules, for example:

* Feed staleness / heartbeat violations
* Deprecated proxy usage
* Decimal mismatches

These extensions should not require changes to on-chain contracts.
