# Architecture

## Overview
This project uses a lightweight offchain monitor to continuously scan protocols for oracle usage and compare feeds against known metadata (e.g., deprecated / not recommended). When a violation is found, the system writes an onchain compliance signal.

## Components

### 1) Oracle Scanner (CRE Workflow)
- Input: `protocol address`, `chain`
- Collects the feeds used by the protocol (via known interface patterns or configured mappings)
- Checks each feed against a “feed status source” (deprecated / recommended / unknown)
- Output: a structured result (compliant / non-compliant, reason)

### 2) Oracle Registry Contract
- Receives reports from the scanner
- Stores the latest status per (protocol, feed)
- Emits events that other apps / dashboards / governance can subscribe to

### 3) Dashboard (Optional, but demo-friendly)
- Displays a protocol’s feeds and their status
- Shows historical alerts (from onchain events)
- Provides “shareable” links for judges

## Data flow

Protocol Address
      ↓
CRE Workflow: oracle_scan
      ↓
Feed status check (deprecated / recommended)
      ↓
OracleRegistry.reportNonCompliant(protocol, feed, reason)
      ↓
Event emitted: OracleNonCompliant(protocol, feed, reason)
      ↓
Dashboard indexes events and displays findings

## Key Design Choices
- **CRE** is used to coordinate and automate the monitoring workflow
- Onchain events enable composability: anyone can subscribe or build on top
- Start simple: one chain + one example protocol + one deprecated feed scenario
