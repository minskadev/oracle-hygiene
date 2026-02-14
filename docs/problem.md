# Oracle Hygiene: Risk Detection for Feed Selection and Freshness

## Problem

Protocols often integrate Chainlink feeds once and rarely revisit them. Over time this can introduce silent risk:

- feed address is deprecated or no longer recommended
- feed freshness drifts beyond expected heartbeat
- integration assumptions change while protocol code remains static

At the contract level, reads may still succeed, so these failures are easy to miss until incident response.

## Why this matters

Oracle hygiene is dependency hygiene for onchain systems:

- feed metadata changes over time
- protocol integrations do not auto-upgrade
- risk accumulates unless monitored continuously

## Current implemented checks

The current codebase automatically evaluates:

1. Deprecated/non-recommended feeds from static status data.
2. Heartbeat freshness using `latestRoundData().updatedAt` vs configured `heartbeatSeconds`.

## What success looks like

A protocol operator or risk team can:

1. Point to protocol address(es).
2. Discover feeds used by those targets.
3. Receive machine-readable findings (`COMPLIANT` / `NON_COMPLIANT` with reason).
4. Verify onchain evidence through `OracleRegistry` events and tx hashes.

## Non-goals

- replacing oracle infrastructure
- protocol exploit simulation/economic modeling
- universal protocol parser coverage

This project is focused on monitoring and signaling, not prevention.
