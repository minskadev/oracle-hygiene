# Judging Notes

## One-liner
A CRE-powered oracle hygiene monitor that detects deprecated / unsafe Chainlink feed usage and emits onchain compliance signals.

## What it does
- Accepts a protocol address + chain
- Determines which Chainlink feeds the protocol uses (demo supports a defined interface / mapping)
- Checks feed status (deprecated / recommended / unknown)
- If non-compliant, writes to an onchain registry and emits:
  - `OracleNonCompliant(protocol, oracleRef, reporter, reason)`
- Stores the latest report at `reports[protocol][oracleRef]`:
  - `status`
  - `updatedAt`
  - `reporter`
  - `reason`

## Why it matters
Protocols often forget to update oracle integrations. Deprecated feeds create hidden risk that is hard to detect until after an incident. This tool makes oracle hygiene visible and actionable.

## Why CRE
CRE is used as the workflow layer to:
- automate recurring scanning
- standardize reporting across protocols and chains
- optionally trigger predefined responses (alerts, registry updates)

## What to look at in the repo
- `/docs` for problem + architecture + demo flow
- `/src/OracleRegistry.sol` for onchain signal primitives
- `/cre/oracle-hygiene-scan/main.ts` for monitoring logic
- `/dashboard` (if included) for user-facing report

## Demo success criteria
- Running the workflow produces a non-compliance finding
- The workflow emits an onchain event through OracleRegistry
- The finding is visible via logs or a dashboard
