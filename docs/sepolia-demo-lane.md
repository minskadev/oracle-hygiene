# Sepolia Demo Lane

CRE-15 Sepolia lane artifacts and replay commands.

## Contracts

- OracleRegistry: `0x29ac5549c95f045Ee65B356594fdd0f2f73D2675`
- OracleRegistryReceiver: `0x7Fc130f8fbcE8e80f82Ba4F1575cc0a7C8C8478a`
- DemoLendingProtocol (priceFeed getter): `0xB2FCef2Ce6AdF4b66E4aC0E74298C3c97307f363`
- DemoLendingProtocol `priceFeed()`: `0x694AA1769357215DE4FAC081bf1f309aDC325306` (ETH/USD)

## Known Tx Hashes

- OracleRegistry deployment:
  - `0x26791fd91db727404bf094e56f71dc6cb3f80f344889ec4d29b83944bc9e3e19`
  - https://sepolia.etherscan.io/tx/0x26791fd91db727404bf094e56f71dc6cb3f80f344889ec4d29b83944bc9e3e19
- Reporter bootstrap (`setReporter`):
  - `0x6a8ed691d5161323215670601bb8de8f2f32f6ed90cbb764f057e266cf9e7048`
  - https://sepolia.etherscan.io/tx/0x6a8ed691d5161323215670601bb8de8f2f32f6ed90cbb764f057e266cf9e7048

## CRE-15 Feed Fixtures

- COMPLIANT feed: `0x694AA1769357215DE4FAC081bf1f309aDC325306`
- NON_COMPLIANT feed: `0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43`

These are wired in `cre/data/feeds/11155111.json` and `cre/oracle-hygiene-scan/config.production.json`.

## Run Commands

```bash
export TESTNET_RPC_URL=https://ethereum-sepolia-rpc.publicnode.com
export ORACLE_REGISTRY=0x29ac5549c95f045Ee65B356594fdd0f2f73D2675
export ORACLE_REGISTRY_RECEIVER=0x7Fc130f8fbcE8e80f82Ba4F1575cc0a7C8C8478a
export DEMO_PROTOCOL=0xB2FCef2Ce6AdF4b66E4aC0E74298C3c97307f363
```

Check reporter allowlist status for receiver:

```bash
cast call "$ORACLE_REGISTRY" "isReporter(address)(bool)" "$ORACLE_REGISTRY_RECEIVER" --rpc-url "$TESTNET_RPC_URL"
```

If the call returns `false`, allowlist receiver (owner key required):

```bash
cast send "$ORACLE_REGISTRY" "setReporter(address,bool)" "$ORACLE_REGISTRY_RECEIVER" true \
  --rpc-url "$TESTNET_RPC_URL" \
  --private-key "$ORACLE_REGISTRY_OWNER_PRIVATE_KEY"
```

Run CRE production workflow and capture tx hashes:

```bash
cd cre
cre -e .env -T production-settings workflow simulate ./oracle-hygiene-scan \
  --broadcast \
  --non-interactive \
  --trigger-index 0 | tee /tmp/cre-sepolia.log

grep -Eo 'txHash=0x[0-9a-fA-F]{64}' /tmp/cre-sepolia.log | sort -u
```

## Dashboard Share Link

After running, open:

`http://localhost:3000/?network=sepolia&protocol=0xB2FCef2Ce6AdF4b66E4aC0E74298C3c97307f363`
