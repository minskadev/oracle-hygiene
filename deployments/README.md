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

- compliant and non-compliant demo protocol addresses
- feed addresses used by each demo protocol
- deploy tx hashes and explorer URLs
- prebuilt `SEPOLIA_PROTOCOL_TARGETS` value for config sync

Do not store private keys in any file under this directory.
