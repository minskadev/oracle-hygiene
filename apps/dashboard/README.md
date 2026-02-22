# Dashboard

Minimal Next.js dashboard for reading `OracleStatusUpdated` events from `OracleRegistry`.

## Run locally

```bash
cp .env.example .env.local
```

Set:

- `NEXT_PUBLIC_LOCAL_RPC_URL`
- `NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY`
- Optional: `NEXT_PUBLIC_LOCAL_START_BLOCK`
- Optional Sepolia mode:
  - `NEXT_PUBLIC_SEPOLIA_RPC_URL`
  - `NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY`
  - Recommended on public RPCs: `NEXT_PUBLIC_SEPOLIA_START_BLOCK` (set to your registry deploy block)

Then run:

```bash
bun install
bun run dev
```

Open `http://localhost:3000` and load reports for a protocol address.
Use `?network=sepolia&protocol=0x...` to open a share link in Sepolia mode.
