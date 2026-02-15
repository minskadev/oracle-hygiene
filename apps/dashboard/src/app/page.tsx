"use client";

import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { usePathname, useRouter } from "next/navigation";
import { getAddress, isAddress } from "viem";
import { getNetworkOptions, isNetworkKey, NetworkKey, resolveNetworkConfig } from "@/lib/networks";
import {
  fetchLatestOracleReports,
  fetchOracleReportHistory,
  OracleReportRow,
} from "@/lib/oracleReports";

interface TableColumn {
  id: string;
  label: string;
  description: string;
}

function getTableColumns(showHistory: boolean): TableColumn[] {
  return [
    {
      id: "oracleRef",
      label: "Oracle Reference",
      description: "Unique identifier for the oracle in this protocol.",
    },
    {
      id: "feedAddress",
      label: "Feed Address",
      description: "Chainlink feed contract currently linked to this oracle.",
    },
    {
      id: "status",
      label: "Compliance Status",
      description: showHistory
        ? "Status at the time this report event was submitted."
        : "Latest OracleRegistry policy result.",
    },
    {
      id: "updatedAt",
      label: "Last Updated",
      description: showHistory
        ? "Timestamp captured for this specific onchain report event."
        : "When this status was last reported onchain.",
    },
    {
      id: "reason",
      label: "Reason",
      description: "Reason code and parsed details.",
    },
    {
      id: "reporter",
      label: "Reporter",
      description: "Address that submitted the report.",
    },
    {
      id: "txHash",
      label: "Transaction",
      description: showHistory
        ? "Transaction hash that produced this report event."
        : "Latest tx hash for this status update.",
    },
  ];
}

type LoadMode = "manual" | "auto";

function formatUnixSeconds(unixSeconds: bigint): string {
  const value = Number(unixSeconds);
  if (!Number.isFinite(value) || value <= 0) {
    return "-";
  }
  return new Date(value * 1000).toLocaleString();
}

function formatUnixMillis(unixMillis: number | null): string {
  if (!unixMillis || !Number.isFinite(unixMillis) || unixMillis <= 0) {
    return "-";
  }
  return new Date(unixMillis).toLocaleTimeString();
}

function statusClass(status: number): string {
  if (status === 1) {
    return "status-compliant";
  }
  if (status === 2) {
    return "status-non-compliant";
  }
  return "status-unknown";
}

function errorMessage(error: unknown): string {
  if (error instanceof Error && error.message.length > 0) {
    return error.message;
  }
  return "Failed to load reports. Check RPC URL, OracleRegistry address, and node availability.";
}

function isTruthyParam(value: string | null): boolean {
  if (!value) {
    return false;
  }
  const normalized = value.trim().toLowerCase();
  return normalized === "1" || normalized === "true" || normalized === "yes" || normalized === "on";
}

function parseReason(reason: string): { code: string | null; detail: string } {
  const normalized = reason.trim();
  if (normalized.length === 0 || normalized === "-") {
    return { code: null, detail: "-" };
  }

  const matched = normalized.match(/^([A-Z_]+):\s*(.*)$/);
  if (!matched) {
    return { code: null, detail: normalized };
  }

  return {
    code: matched[1],
    detail: matched[2].trim().length > 0 ? matched[2].trim() : "-",
  };
}

function reasonBadgeClass(code: string): string {
  if (code === "DEPRECATED_FEED" || code === "HEARTBEAT_EXCEEDED") {
    return "reason-badge-critical";
  }
  if (code === "HEARTBEAT_OK" || code === "RECOMMENDED_FEED") {
    return "reason-badge-good";
  }
  return "reason-badge-neutral";
}

function shortenHash(value: string): string {
  if (value.length <= 18) {
    return value;
  }
  return `${value.slice(0, 10)}...${value.slice(-8)}`;
}

function toRiskScoreClass(score: number | null): string {
  if (score === null) {
    return "risk-unknown";
  }
  if (score >= 80) {
    return "risk-healthy";
  }
  if (score >= 60) {
    return "risk-warning";
  }
  return "risk-critical";
}

export default function DashboardPage() {
  const router = useRouter();
  const pathname = usePathname();

  const networkOptions = useMemo(() => getNetworkOptions(), []);
  const autoLoadKey = useRef<string | null>(null);

  const [protocol, setProtocol] = useState("");
  const [network, setNetwork] = useState<NetworkKey>("local");
  const [isDemoMode, setIsDemoMode] = useState(false);
  const [showHistory, setShowHistory] = useState(false);
  const [reports, setReports] = useState<OracleReportRow[]>([]);
  const [loading, setLoading] = useState(false);
  const [hasLoaded, setHasLoaded] = useState(false);
  const [queryHydrated, setQueryHydrated] = useState(false);
  const [lastRefreshAtMillis, setLastRefreshAtMillis] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);

  useEffect(() => {
    if (typeof window === "undefined") {
      return;
    }

    const urlParams = new URLSearchParams(window.location.search);

    const protocolParam = urlParams.get("protocol");
    if (protocolParam) {
      setProtocol(protocolParam);
    }

    setIsDemoMode(isTruthyParam(urlParams.get("demo")));
    setShowHistory(isTruthyParam(urlParams.get("history")));

    const networkParam = urlParams.get("network");
    if (isNetworkKey(networkParam)) {
      if (networkParam !== "sepolia" || networkOptions.some((option) => option.key === "sepolia")) {
        setNetwork(networkParam);
      }
    }

    setQueryHydrated(true);
  }, [networkOptions]);

  const protocolValidation = useMemo(() => {
    const value = protocol.trim();
    if (value.length === 0) {
      return null;
    }
    return isAddress(value) ? null : "Enter a valid 0x protocol address.";
  }, [protocol]);

  const canLoad = !loading && protocol.trim().length > 0 && protocolValidation === null;
  const networkResult = useMemo(() => resolveNetworkConfig(network), [network]);
  const explorerTxBaseUrl = networkResult.ok ? networkResult.config.explorerTxBaseUrl : undefined;
  const tableColumns = useMemo(() => getTableColumns(showHistory), [showHistory]);

  const summary = useMemo(() => {
    const total = reports.length;
    const compliant = reports.filter((row) => row.status === 1).length;
    const nonCompliant = reports.filter((row) => row.status === 2).length;

    const lastOnchainUpdated = reports.reduce((latest, row) => {
      return row.updatedAt > latest ? row.updatedAt : latest;
    }, 0n);

    const reasonCodes = new Map<string, number>();
    for (const row of reports) {
      const parsed = parseReason(row.reason);
      if (!parsed.code) {
        continue;
      }
      reasonCodes.set(parsed.code, (reasonCodes.get(parsed.code) ?? 0) + 1);
    }

    let topReasonCode: string | null = null;
    let topReasonCount = 0;
    for (const [code, count] of reasonCodes.entries()) {
      if (count > topReasonCount) {
        topReasonCode = code;
        topReasonCount = count;
      }
    }

    const riskScore =
      total === 0 ? null : Math.max(0, Math.min(100, Math.round((1 - nonCompliant / total) * 100)));

    return {
      total,
      compliant,
      nonCompliant,
      riskScore,
      topReasonCode,
      topReasonCount,
      lastOnchainUpdated,
    };
  }, [reports]);

  const loadReports = useCallback(
    async (_mode: LoadMode) => {
      setInfo(null);
      setError(null);

      const protocolValue = protocol.trim();
      if (!isAddress(protocolValue)) {
        setError("Enter a valid protocol address before loading reports.");
        setHasLoaded(false);
        setReports([]);
        return;
      }

      if (!networkResult.ok) {
        setError(networkResult.error);
        setHasLoaded(false);
        setReports([]);
        return;
      }

      const protocolAddress = getAddress(protocolValue);

      setLoading(true);
      setHasLoaded(false);

      try {
        const params = new URLSearchParams();
        params.set("protocol", protocolAddress);
        params.set("network", network);
        if (isDemoMode) {
          params.set("demo", "1");
        }
        if (showHistory) {
          params.set("history", "1");
        }
        router.replace(`${pathname}?${params.toString()}`);

        const rows = showHistory
          ? await fetchOracleReportHistory({
              protocol: protocolAddress,
              rpcUrl: networkResult.config.rpcUrl,
              oracleRegistry: networkResult.config.oracleRegistry,
              fromBlock: networkResult.config.startBlock,
            })
          : await fetchLatestOracleReports({
              protocol: protocolAddress,
              rpcUrl: networkResult.config.rpcUrl,
              oracleRegistry: networkResult.config.oracleRegistry,
              fromBlock: networkResult.config.startBlock,
            });

        setReports(rows);
        setHasLoaded(true);
        setProtocol(protocolAddress);
        setLastRefreshAtMillis(Date.now());
      } catch (loadError) {
        setError(errorMessage(loadError));
        setReports([]);
      } finally {
        setLoading(false);
      }
    },
    [isDemoMode, network, networkResult, pathname, protocol, router, showHistory],
  );

  useEffect(() => {
    if (!queryHydrated) {
      return;
    }

    const protocolValue = protocol.trim();
    if (!isAddress(protocolValue)) {
      return;
    }

    const key = `${network}:${getAddress(protocolValue)}:${isDemoMode ? "demo" : "standard"}:${showHistory ? "history" : "latest"}`;
    if (autoLoadKey.current === key) {
      return;
    }

    autoLoadKey.current = key;
    void loadReports("auto");
  }, [isDemoMode, loadReports, network, protocol, queryHydrated, showHistory]);

  const handleCopyShareLink = async () => {
    setInfo(null);
    setError(null);

    const protocolValue = protocol.trim();
    if (!isAddress(protocolValue)) {
      setError("Enter a valid protocol address before copying a share link.");
      return;
    }

    if (typeof window === "undefined") {
      return;
    }

    const shareParams = new URLSearchParams();
    shareParams.set("protocol", getAddress(protocolValue));
    shareParams.set("network", network);
    if (isDemoMode) {
      shareParams.set("demo", "1");
    }
    if (showHistory) {
      shareParams.set("history", "1");
    }

    const url = `${window.location.origin}${pathname}?${shareParams.toString()}`;

    try {
      await navigator.clipboard.writeText(url);
      setInfo("Share link copied.");
    } catch {
      setError("Clipboard access failed. Copy the URL from your browser address bar.");
    }
  };

  const toggleDemoMode = (enabled: boolean) => {
    setInfo(null);
    setError(null);
    setIsDemoMode(enabled);

    const params = new URLSearchParams();
    const protocolValue = protocol.trim();
    if (isAddress(protocolValue)) {
      params.set("protocol", getAddress(protocolValue));
    }
    params.set("network", network);
    if (enabled) {
      params.set("demo", "1");
    }
    if (showHistory) {
      params.set("history", "1");
    }
    router.replace(`${pathname}?${params.toString()}`);
  };

  const toggleShowHistory = (enabled: boolean) => {
    setInfo(null);
    setError(null);
    setShowHistory(enabled);

    const params = new URLSearchParams();
    const protocolValue = protocol.trim();
    if (isAddress(protocolValue)) {
      params.set("protocol", getAddress(protocolValue));
    }
    params.set("network", network);
    if (isDemoMode) {
      params.set("demo", "1");
    }
    if (enabled) {
      params.set("history", "1");
    }
    router.replace(`${pathname}?${params.toString()}`);
  };

  return (
    <main className="page">
      <section className="card">
        <div className="card-header">
          <h1>Oracle Hygiene Dashboard</h1>
          <p>
            Mission Control view for oracle compliance reports from OracleRegistry events.
          </p>
        </div>

        {isDemoMode ? (
          <div className="demo-strip">
            <div>
              <strong>Mission Control Demo Mode</strong>
              <p>
                Manual refresh mode for demo stability. Last load: {formatUnixMillis(lastRefreshAtMillis)}.
              </p>
            </div>
            <div className="demo-actions">
              <button className="btn btn-secondary" type="button" onClick={() => void loadReports("manual")}>
                Refresh now
              </button>
              <button className="btn btn-secondary" type="button" onClick={() => void handleCopyShareLink()}>
                Copy share link
              </button>
              <button className="btn btn-secondary" type="button" onClick={() => toggleDemoMode(false)}>
                Exit demo mode
              </button>
            </div>
          </div>
        ) : (
          <form
            className="controls"
            onSubmit={(event) => {
              event.preventDefault();
              void loadReports("manual");
            }}
          >
            <div className="control-row">
              <div className="field">
                <label htmlFor="protocol">Protocol address</label>
                <input
                  id="protocol"
                  name="protocol"
                  type="text"
                  placeholder="0x..."
                  value={protocol}
                  onChange={(event) => setProtocol(event.target.value)}
                  autoComplete="off"
                  spellCheck={false}
                />
              </div>

              <div className="field">
                <label htmlFor="network">Network</label>
                <select
                  id="network"
                  name="network"
                  value={network}
                  onChange={(event) => setNetwork(event.target.value as NetworkKey)}
                >
                  {networkOptions.map((option) => (
                    <option key={option.key} value={option.key}>
                      {option.label}
                    </option>
                  ))}
                </select>
              </div>

              <button className="btn btn-primary" type="submit" disabled={!canLoad}>
                {loading ? "Loading..." : "Load reports"}
              </button>

              <button className="btn btn-secondary" type="button" onClick={() => void handleCopyShareLink()}>
                Copy share link
              </button>
              <button className="btn btn-secondary" type="button" onClick={() => toggleDemoMode(true)}>
                Enter demo mode
              </button>
            </div>

            {protocolValidation ? <p className="message message-error">{protocolValidation}</p> : null}
            <p className="hint">
              Local mode reads from <code>NEXT_PUBLIC_LOCAL_RPC_URL</code> and{" "}
              <code>NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY</code>. Sepolia mode reads from{" "}
              <code>NEXT_PUBLIC_SEPOLIA_RPC_URL</code> and{" "}
              <code>NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY</code>.
            </p>
          </form>
        )}

        <div className="history-strip">
          <label className="history-toggle">
            <input
              type="checkbox"
              checked={showHistory}
              onChange={(event) => toggleShowHistory(event.target.checked)}
            />
            <span>Show history (before/after remediation events)</span>
          </label>
          <p>
            {showHistory
              ? "Displaying full status transition history per oracle reference."
              : "Displaying only the latest status per oracle reference."}
          </p>
        </div>

        {error ? <p className="message message-error">{error}</p> : null}
        {info ? <p className="message message-info">{info}</p> : null}

        <section className="summary-grid">
          <article className={`summary-card summary-card-score ${toRiskScoreClass(summary.riskScore)}`}>
            <span className="summary-label">Risk Score</span>
            <span className="summary-value">{summary.riskScore === null ? "-" : `${summary.riskScore}/100`}</span>
            <span className="summary-subtitle">
              {showHistory
                ? "Higher is safer. Computed from visible historical rows."
                : "Higher is safer. Computed from current report mix."}
            </span>
          </article>
          <article className="summary-card">
            <span className="summary-label">Non-Compliant</span>
            <span className="summary-value">{summary.nonCompliant}</span>
            <span className="summary-subtitle">Rows marked `NON_COMPLIANT`.</span>
          </article>
          <article className="summary-card">
            <span className="summary-label">Compliant</span>
            <span className="summary-value">{summary.compliant}</span>
            <span className="summary-subtitle">Rows marked `COMPLIANT`.</span>
          </article>
          <article className="summary-card">
            <span className="summary-label">Last Onchain Update</span>
            <span className="summary-value">{formatUnixSeconds(summary.lastOnchainUpdated)}</span>
            <span className="summary-subtitle">
              {summary.topReasonCode
                ? `Top reason: ${summary.topReasonCode} (${summary.topReasonCount})`
                : "No reason codes yet."}
            </span>
          </article>
        </section>

        {hasLoaded && reports.length === 0 && !error ? (
          <p className="empty-state">
            {showHistory
              ? "No report history found for this protocol."
              : "No reports found for this protocol."}
          </p>
        ) : null}

        {reports.length > 0 ? (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  {tableColumns.map((column) => (
                    <th key={column.id}>
                      <span className="header-title">{column.label}</span>
                      <span className="header-description">{column.description}</span>
                    </th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {reports.map((report) => (
                  <tr key={`${report.oracleRef}-${report.blockNumber}-${report.logIndex}`}>
                    <td>
                      <code>{report.oracleRef}</code>
                    </td>
                    <td>
                      {report.feedAddress ? <code>{report.feedAddress}</code> : "-"}
                    </td>
                    <td>
                      <span className={`status-badge ${statusClass(report.status)}`}>
                        {report.statusLabel}
                      </span>
                    </td>
                    <td>{formatUnixSeconds(report.updatedAt)}</td>
                    <td>
                      {(() => {
                        const parsed = parseReason(report.reason);
                        return (
                          <div className="reason-cell">
                            {parsed.code ? (
                              <span className={`reason-badge ${reasonBadgeClass(parsed.code)}`}>{parsed.code}</span>
                            ) : null}
                            <span className="reason-detail">{parsed.detail}</span>
                          </div>
                        );
                      })()}
                    </td>
                    <td>
                      <code>{report.reporter}</code>
                    </td>
                    <td>
                      {report.txHash ? (
                        explorerTxBaseUrl ? (
                          <a href={`${explorerTxBaseUrl}${report.txHash}`} target="_blank" rel="noreferrer">
                            <code>{shortenHash(report.txHash)}</code>
                          </a>
                        ) : (
                          <code>{shortenHash(report.txHash)}</code>
                        )
                      ) : (
                        "-"
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : null}

        {loading && !error ? <p className="loading-state">Loading reports...</p> : null}
      </section>
    </main>
  );
}
