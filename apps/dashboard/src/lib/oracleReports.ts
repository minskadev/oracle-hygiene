import { OracleRegistry as OracleRegistryAbi } from "../../../../cre/contracts/abi/OracleRegistry";
import {
  Address,
  Hex,
  Log,
  createPublicClient,
  decodeEventLog,
  getAddress,
  http,
  isAddress,
  parseAbiItem,
} from "viem";

const ORACLE_STATUS_UPDATED_V1 = parseAbiItem(
  "event OracleStatusUpdated(address indexed protocol, bytes32 indexed oracleRef, uint8 status, address indexed reporter, string reason)",
);
const ORACLE_STATUS_UPDATED_V2 = parseAbiItem(
  "event OracleStatusUpdated(address indexed protocol, bytes32 indexed oracleRef, uint8 status, address indexed reporter, string reason, uint64 updatedAt)",
);

const STATUS_LABELS: Record<number, string> = {
  0: "UNKNOWN",
  1: "COMPLIANT",
  2: "NON_COMPLIANT",
};

const DEFAULT_LOG_CHUNK_SIZE = 50_000n;
type OracleStatusEventAbi = typeof ORACLE_STATUS_UPDATED_V1 | typeof ORACLE_STATUS_UPDATED_V2;

interface DecodedLog {
  oracleRef: Hex;
  status: number;
  reporter: Address;
  reason: string;
  updatedAt?: bigint;
  txHash: Hex | null;
  blockNumber: bigint;
  logIndex: bigint;
}

export interface OracleReportRow {
  oracleRef: Hex;
  feedAddress: Address | null;
  status: number;
  statusLabel: string;
  updatedAt: bigint;
  reason: string;
  reporter: Address;
  txHash: Hex | null;
  blockNumber: bigint;
  logIndex: bigint;
}

interface FetchOracleReportsParams {
  protocol: Address;
  rpcUrl: string;
  oracleRegistry: Address;
  fromBlock?: bigint;
}

function toBigInt(value: bigint | number | null | undefined): bigint {
  if (typeof value === "bigint") {
    return value;
  }
  if (typeof value === "number") {
    return BigInt(value);
  }
  return 0n;
}

function decodeFeedAddress(oracleRef: Hex): Address | null {
  if (oracleRef.length !== 66) {
    return null;
  }

  const withoutPrefix = oracleRef.slice(2);
  const leading = withoutPrefix.slice(0, 24);
  if (!/^0+$/.test(leading)) {
    return null;
  }

  const candidate = `0x${withoutPrefix.slice(24)}` as Address;
  if (!isAddress(candidate)) {
    return null;
  }

  return getAddress(candidate);
}

function parseOracleStatusUpdated(log: Log) {
  const parseWith = (eventAbi: typeof ORACLE_STATUS_UPDATED_V1 | typeof ORACLE_STATUS_UPDATED_V2) =>
    decodeEventLog({
      abi: [...OracleRegistryAbi, eventAbi] as const,
      data: log.data,
      topics: log.topics,
      eventName: "OracleStatusUpdated",
    });

  try {
    return parseWith(ORACLE_STATUS_UPDATED_V2);
  } catch {
    return parseWith(ORACLE_STATUS_UPDATED_V1);
  }
}

function decodeOracleStatusUpdated(log: Log): DecodedLog | null {
  try {
    const decoded = parseOracleStatusUpdated(log);
    return {
      oracleRef: decoded.args.oracleRef,
      status: Number(decoded.args.status),
      reporter: decoded.args.reporter,
      reason: decoded.args.reason,
      updatedAt: (decoded.args as { updatedAt?: bigint }).updatedAt,
      txHash: log.transactionHash ?? null,
      blockNumber: toBigInt(log.blockNumber),
      logIndex: toBigInt(log.logIndex),
    };
  } catch {
    return null;
  }
}

function isNewer(candidate: DecodedLog, current: DecodedLog): boolean {
  if (candidate.blockNumber > current.blockNumber) {
    return true;
  }
  if (candidate.blockNumber < current.blockNumber) {
    return false;
  }
  return candidate.logIndex > current.logIndex;
}

function toStatusLabel(status: number): string {
  return STATUS_LABELS[status] ?? `UNKNOWN(${status})`;
}

function toErrorMessage(error: unknown): string {
  if (error instanceof Error) {
    const details = (error as { details?: string }).details;
    return details ? `${error.message} ${details}` : error.message;
  }

  if (typeof error === "string") {
    return error;
  }

  try {
    return JSON.stringify(error);
  } catch {
    return String(error);
  }
}

function parseMaxBlockRange(error: unknown): bigint | null {
  const message = toErrorMessage(error);
  const match =
    message.match(/maximum block range:\s*([0-9]+)/i) ??
    message.match(/max(?:imum)? block range[^0-9]*([0-9]+)/i);
  if (!match) {
    return null;
  }

  try {
    return BigInt(match[1]);
  } catch {
    return null;
  }
}

async function getLogsWithRangeFallback(
  publicClient: ReturnType<typeof createPublicClient>,
  params: {
    address: Address;
    event: OracleStatusEventAbi;
    args: { protocol: Address };
    fromBlock: bigint;
    toBlock: bigint | "latest";
  },
): Promise<Log[]> {
  const resolvedToBlock =
    params.toBlock === "latest" ? await publicClient.getBlockNumber() : params.toBlock;

  try {
    return await publicClient.getLogs({
      ...params,
      toBlock: resolvedToBlock,
    } as any);
  } catch (error) {
    const message = toErrorMessage(error).toLowerCase();
    const isRangeError =
      message.includes("maximum block range") || message.includes("exceed maximum block range");
    if (!isRangeError) {
      throw error;
    }

    const parsedRange = parseMaxBlockRange(error);
    const chunkSize =
      parsedRange && parsedRange > 0n ? parsedRange : DEFAULT_LOG_CHUNK_SIZE;

    const logs: Log[] = [];
    let chunkFrom = params.fromBlock;

    while (chunkFrom <= resolvedToBlock) {
      const chunkTo = chunkFrom + chunkSize - 1n;
      const boundedChunkTo = chunkTo > resolvedToBlock ? resolvedToBlock : chunkTo;
      const chunkLogs = await publicClient.getLogs({
        ...params,
        fromBlock: chunkFrom,
        toBlock: boundedChunkTo,
      } as any);
      logs.push(...chunkLogs);
      chunkFrom = boundedChunkTo + 1n;
    }

    return logs;
  }
}

function compareByBlockAndLogDesc(
  a: { blockNumber: bigint; logIndex: bigint },
  b: { blockNumber: bigint; logIndex: bigint },
): number {
  if (a.blockNumber === b.blockNumber) {
    if (a.logIndex === b.logIndex) {
      return 0;
    }
    return a.logIndex > b.logIndex ? -1 : 1;
  }
  return a.blockNumber > b.blockNumber ? -1 : 1;
}

function toOracleReportRows(
  entries: DecodedLog[],
  blockTimestampByNumber: Map<bigint, bigint>,
): OracleReportRow[] {
  return entries
    .map((entry) => {
      const updatedAt = entry.updatedAt ?? blockTimestampByNumber.get(entry.blockNumber) ?? 0n;
      return {
        oracleRef: entry.oracleRef,
        feedAddress: decodeFeedAddress(entry.oracleRef),
        status: entry.status,
        statusLabel: toStatusLabel(entry.status),
        updatedAt,
        reason: entry.reason.length > 0 ? entry.reason : "-",
        reporter: entry.reporter,
        txHash: entry.txHash,
        blockNumber: entry.blockNumber,
        logIndex: entry.logIndex,
      };
    })
    .sort(compareByBlockAndLogDesc);
}

async function fetchDecodedOracleStatusLogs(params: FetchOracleReportsParams): Promise<{
  decodedLogs: DecodedLog[];
  blockTimestampByNumber: Map<bigint, bigint>;
}> {
  const publicClient = createPublicClient({
    transport: http(params.rpcUrl),
  });
  const fromBlock = params.fromBlock ?? 0n;

  const [logsV1, logsV2] = await Promise.all([
    getLogsWithRangeFallback(publicClient, {
      address: params.oracleRegistry,
      event: ORACLE_STATUS_UPDATED_V1,
      args: { protocol: params.protocol },
      fromBlock,
      toBlock: "latest",
    }),
    getLogsWithRangeFallback(publicClient, {
      address: params.oracleRegistry,
      event: ORACLE_STATUS_UPDATED_V2,
      args: { protocol: params.protocol },
      fromBlock,
      toBlock: "latest",
    }),
  ]);

  const rawLogs: Log[] = [...logsV1, ...logsV2];
  const decodedLogs = rawLogs
    .map((log) => decodeOracleStatusUpdated(log))
    .filter((entry): entry is DecodedLog => entry !== null);
  if (decodedLogs.length === 0) {
    return {
      decodedLogs: [],
      blockTimestampByNumber: new Map<bigint, bigint>(),
    };
  }
  const uniqueBlocks = Array.from(
    new Set(decodedLogs.map((entry) => entry.blockNumber.toString())),
    (value) => BigInt(value),
  );

  const blockTimestampByNumber = new Map<bigint, bigint>();
  await Promise.all(
    uniqueBlocks.map(async (blockNumber) => {
      const block = await publicClient.getBlock({ blockNumber });
      blockTimestampByNumber.set(blockNumber, block.timestamp);
    }),
  );

  return {
    decodedLogs,
    blockTimestampByNumber,
  };
}

export async function fetchLatestOracleReports(
  params: FetchOracleReportsParams,
): Promise<OracleReportRow[]> {
  const { decodedLogs, blockTimestampByNumber } = await fetchDecodedOracleStatusLogs(params);
  if (decodedLogs.length === 0) {
    return [];
  }

  const latestByOracleRef = new Map<string, DecodedLog>();
  for (const entry of decodedLogs) {
    const key = entry.oracleRef.toLowerCase();
    const current = latestByOracleRef.get(key);
    if (!current || isNewer(entry, current)) {
      latestByOracleRef.set(key, entry);
    }
  }

  return toOracleReportRows(Array.from(latestByOracleRef.values()), blockTimestampByNumber);
}

export async function fetchOracleReportHistory(
  params: FetchOracleReportsParams,
): Promise<OracleReportRow[]> {
  const { decodedLogs, blockTimestampByNumber } = await fetchDecodedOracleStatusLogs(params);
  if (decodedLogs.length === 0) {
    return [];
  }
  return toOracleReportRows(decodedLogs, blockTimestampByNumber);
}
