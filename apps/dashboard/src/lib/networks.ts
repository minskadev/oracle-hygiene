import { Address, getAddress, isAddress } from "viem";

export type NetworkKey = "local" | "sepolia";

interface RawNetworkConfig {
  key: NetworkKey;
  label: string;
  rpcUrlEnv: string | undefined;
  oracleRegistryEnv: string | undefined;
  startBlockEnv?: string | undefined;
  explorerTxBaseUrl?: string | undefined;
}

export interface NetworkConfig {
  key: NetworkKey;
  label: string;
  rpcUrl: string;
  oracleRegistry: Address;
  startBlock?: bigint;
  explorerTxBaseUrl?: string;
}

const RAW_NETWORKS: Record<NetworkKey, RawNetworkConfig> = {
  local: {
    key: "local",
    label: "Local Anvil",
    rpcUrlEnv: process.env.NEXT_PUBLIC_LOCAL_RPC_URL,
    oracleRegistryEnv: process.env.NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY,
    startBlockEnv: process.env.NEXT_PUBLIC_LOCAL_START_BLOCK,
    explorerTxBaseUrl: undefined,
  },
  sepolia: {
    key: "sepolia",
    label: "Sepolia",
    rpcUrlEnv: process.env.NEXT_PUBLIC_SEPOLIA_RPC_URL,
    oracleRegistryEnv: process.env.NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY,
    startBlockEnv: process.env.NEXT_PUBLIC_SEPOLIA_START_BLOCK ?? "10000000",
    explorerTxBaseUrl: "https://sepolia.etherscan.io/tx/",
  },
};

function sanitize(value: string | undefined): string | undefined {
  const trimmed = value?.trim();
  return trimmed && trimmed.length > 0 ? trimmed : undefined;
}

function parseStartBlock(value: string | undefined): bigint | "invalid" | undefined {
  if (!value) {
    return undefined;
  }
  if (!/^\d+$/.test(value)) {
    return "invalid";
  }
  return BigInt(value);
}

export function isNetworkKey(value: string | null): value is NetworkKey {
  return value === "local" || value === "sepolia";
}

export function getNetworkOptions(): Array<{ key: NetworkKey; label: string }> {
  const options: Array<{ key: NetworkKey; label: string }> = [
    { key: "local", label: RAW_NETWORKS.local.label },
  ];

  const sepolia = RAW_NETWORKS.sepolia;
  if (sanitize(sepolia.rpcUrlEnv) && sanitize(sepolia.oracleRegistryEnv)) {
    options.push({ key: "sepolia", label: sepolia.label });
  }

  return options;
}

export function resolveNetworkConfig(
  network: NetworkKey,
): { ok: true; config: NetworkConfig } | { ok: false; error: string } {
  const raw = RAW_NETWORKS[network];
  const rpcUrl = sanitize(raw.rpcUrlEnv);
  const oracleRegistry = sanitize(raw.oracleRegistryEnv);

  if (!rpcUrl) {
    const envName =
      network === "local" ? "NEXT_PUBLIC_LOCAL_RPC_URL" : "NEXT_PUBLIC_SEPOLIA_RPC_URL";
    return {
      ok: false,
      error: `Missing ${envName}. Add it to apps/dashboard/.env.local.`,
    };
  }

  if (!oracleRegistry) {
    const envName =
      network === "local"
        ? "NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY"
        : "NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY";
    return {
      ok: false,
      error: `Missing ${envName}. Add it to apps/dashboard/.env.local.`,
    };
  }

  if (!isAddress(oracleRegistry)) {
    const envName =
      network === "local"
        ? "NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY"
        : "NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY";
    return {
      ok: false,
      error: `${envName} is not a valid address.`,
    };
  }

  const startBlockRaw = sanitize(raw.startBlockEnv);
  const parsedStartBlock = parseStartBlock(startBlockRaw);
  if (parsedStartBlock === "invalid") {
    const envName = network === "local" ? "NEXT_PUBLIC_LOCAL_START_BLOCK" : "NEXT_PUBLIC_SEPOLIA_START_BLOCK";
    return {
      ok: false,
      error: `${envName} must be a non-negative integer block number.`,
    };
  }

  return {
    ok: true,
    config: {
      key: raw.key,
      label: raw.label,
      rpcUrl,
      oracleRegistry: getAddress(oracleRegistry),
      startBlock: parsedStartBlock,
      explorerTxBaseUrl: raw.explorerTxBaseUrl,
    },
  };
}
