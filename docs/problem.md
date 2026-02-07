# Oracle Hygiene: Deprecated / Unsafe Feed Detection

## Problem
Protocols often integrate Chainlink data feeds once, then rarely revisit them. Over time, feeds can become **deprecated**, **superseded**, **migrated**, or otherwise **not recommended** for continued use. When a protocol keeps reading from an outdated feed, it can create silent risk:

- incorrect or stale pricing data
- unexpected aggregator behavior changes
- integration drift (recommended feed moved, but protocol didn’t)
- governance / ops teams don’t notice until after an incident

This is especially dangerous because everything appears "healthy" at the smart contract level: reads still return values and no alarms trigger.

## Why this matters (risk framing)
“Oracle hygiene” is like dependency management for onchain systems:
- dependencies change (feeds, recommended configs, metadata)
- protocols do not automatically receive warnings
- the result is latent technical debt that can become a security or economic incident

## What success looks like
A protocol operator (or risk team) should be able to:
1. Point to a protocol address (or list of addresses)
2. See which feeds it uses
3. Know immediately if any are deprecated / not recommended
4. Have an onchain compliance signal that downstream systems can monitor

## Non-goals (for this hackathon)
- Replacing the oracle system or delivering price data
- Full protocol parsing for every possible architecture
- Solving every oracle risk class (timeouts, deviation, L2 sequencer, etc.)

This project focuses on one crisp thing: **detect and signal deprecated / unsafe oracle feed usage.**
