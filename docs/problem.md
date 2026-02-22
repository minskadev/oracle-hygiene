# Oracle Hygiene: Feed Selection and Freshness Risk

## Problem

Protocols often integrate Chainlink feeds once and rarely revisit those dependencies. Over time, risk accumulates:

- feed addresses can become deprecated or no longer recommended
- heartbeat freshness can drift beyond expected thresholds
- integration assumptions change while protocol code remains static

Because reads may still return values, these issues are easy to miss without continuous monitoring.

## Why it matters

Oracle hygiene is dependency hygiene for onchain systems:

- upstream feed metadata changes
- protocol integrations do not auto-upgrade
- stale or deprecated references can persist silently

## Implemented checks in this repo

1. Deprecated feed detection from Chainlink deprecating-feeds data (live HTTP), with optional demo overrides.
2. Heartbeat freshness checks using `latestRoundData().updatedAt` and configured heartbeat metadata.

## What success looks like

Operators can:

1. point the workflow at protocol targets
2. discover feed usage
3. produce machine-readable findings (`COMPLIANT` / `NON_COMPLIANT` + reason)
4. verify onchain evidence via `OracleRegistry` events and tx hashes

## Non-goals

- replacing oracle infrastructure
- exploit simulation or economic risk modeling
- universal protocol parser coverage

This project is focused on monitoring and signaling, not prevention.
