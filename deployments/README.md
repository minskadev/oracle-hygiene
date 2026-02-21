# Deployment Artifacts

This directory is the canonical location for post-deploy handoff artifacts.

## Sepolia handoff file

Path: `deployments/sepolia-handoff.env`

Produced by: `scripts/sepolia-deploy-and-handoff.sh`

Contains:

- deployed contract addresses
- deploy tx hashes
- explorer URLs
- reporter allowlist verification status
- optional CRE smoke submission tx hash
- generation timestamp

## Sepolia demo target file

Path: `deployments/sepolia-demo-targets.env`

Produced by: `scripts/sepolia-deploy-demo-targets.sh`

Contains:

- mixed demo protocol address (one healthy heartbeat feed + one stale heartbeat feed)
- deprecation-override protocol address (feed from `demoDeprecationOverrides.json`)
- feed addresses used by each demo protocol (healthy + stale heartbeat fixtures + override feed)
- heartbeat/remediation metadata (`DEMO_SEPOLIA_HEARTBEAT_SECONDS`, `DEMO_SEPOLIA_FEEDS_MUTABLE`)
- deploy tx hashes and explorer URLs
- prebuilt `SEPOLIA_PROTOCOL_TARGETS` + `SEPOLIA_PROTOCOL_ADAPTERS` values for config sync

Do not store private keys in any file under this directory.
