# Dashboard

Minimal Next.js dashboard for reading `OracleStatusUpdated` events from `OracleRegistry`.

## Run locally

```bash
cp .env.example .env.local
```

Set:

- `NEXT_PUBLIC_LOCAL_RPC_URL`
- `NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY`
- Optional Sepolia mode:
  - `NEXT_PUBLIC_SEPOLIA_RPC_URL`
  - `NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY`

Then run:

```bash
npm install
npm run dev
```

Open `http://localhost:3000` and load reports for a protocol address.
Use `?network=sepolia&protocol=0x...` to open a share link in Sepolia mode.
