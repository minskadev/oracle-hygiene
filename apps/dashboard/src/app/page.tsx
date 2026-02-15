"use client";

import { useEffect, useMemo, useState } from "react";
import { usePathname, useRouter } from "next/navigation";
import { getAddress, isAddress } from "viem";
import { getNetworkOptions, isNetworkKey, NetworkKey, resolveNetworkConfig } from "@/lib/networks";
import { fetchLatestOracleReports, OracleReportRow } from "@/lib/oracleReports";

const TABLE_COLUMNS = [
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
    description: "Latest OracleRegistry policy result.",
  },
  {
    id: "updatedAt",
    label: "Last Updated",
    description: "When this status was last reported onchain.",
  },
  {
    id: "reason",
    label: "Reason",
    description: "Machine-readable explanation for the status.",
  },
  {
    id: "reporter",
    label: "Reporter",
    description: "Address that submitted the report.",
  },
] as const;

function formatUnixSeconds(unixSeconds: bigint): string {
  const value = Number(unixSeconds);
  if (!Number.isFinite(value) || value <= 0) {
    return "-";
  }
  return new Date(value * 1000).toLocaleString();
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

export default function DashboardPage() {
  const router = useRouter();
  const pathname = usePathname();

  const networkOptions = useMemo(() => getNetworkOptions(), []);

  const [protocol, setProtocol] = useState("");
  const [network, setNetwork] = useState<NetworkKey>("local");
  const [reports, setReports] = useState<OracleReportRow[]>([]);
  const [loading, setLoading] = useState(false);
  const [hasLoaded, setHasLoaded] = useState(false);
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

    const networkParam = urlParams.get("network");
    if (!isNetworkKey(networkParam)) {
      return;
    }

    if (networkParam === "sepolia" && !networkOptions.some((option) => option.key === "sepolia")) {
      return;
    }

    setNetwork(networkParam);
  }, [networkOptions]);

  const protocolValidation = useMemo(() => {
    const value = protocol.trim();
    if (value.length === 0) {
      return null;
    }
    return isAddress(value) ? null : "Enter a valid 0x protocol address.";
  }, [protocol]);

  const canLoad = !loading && protocol.trim().length > 0 && protocolValidation === null;

  const handleLoadReports = async () => {
    setInfo(null);
    setError(null);

    const protocolValue = protocol.trim();
    if (!isAddress(protocolValue)) {
      setError("Enter a valid protocol address before loading reports.");
      setHasLoaded(false);
      setReports([]);
      return;
    }

    const networkResult = resolveNetworkConfig(network);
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
      router.replace(`${pathname}?${params.toString()}`);

      const rows = await fetchLatestOracleReports({
        protocol: protocolAddress,
        rpcUrl: networkResult.config.rpcUrl,
        oracleRegistry: networkResult.config.oracleRegistry,
        fromBlock: networkResult.config.startBlock,
      });

      setReports(rows);
      setHasLoaded(true);
      setProtocol(protocolAddress);
    } catch (loadError) {
      setError(errorMessage(loadError));
      setReports([]);
    } finally {
      setLoading(false);
    }
  };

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

    const url = `${window.location.origin}${pathname}?${shareParams.toString()}`;

    try {
      await navigator.clipboard.writeText(url);
      setInfo("Share link copied.");
    } catch {
      setError("Clipboard access failed. Copy the URL from your browser address bar.");
    }
  };

  return (
    <main className="page">
      <section className="card">
        <div className="card-header">
          <h1>Oracle Hygiene Dashboard</h1>
          <p>Load the latest oracle compliance reports for a protocol from OracleRegistry events.</p>
        </div>

        <form
          className="controls"
          onSubmit={(event) => {
            event.preventDefault();
            void handleLoadReports();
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
          </div>

          {protocolValidation ? <p className="message message-error">{protocolValidation}</p> : null}
          {error ? <p className="message message-error">{error}</p> : null}
          {info ? <p className="message message-info">{info}</p> : null}
          <p className="hint">
            Local mode reads from <code>NEXT_PUBLIC_LOCAL_RPC_URL</code> and{" "}
            <code>NEXT_PUBLIC_LOCAL_ORACLE_REGISTRY</code>. Sepolia mode reads from{" "}
            <code>NEXT_PUBLIC_SEPOLIA_RPC_URL</code> and{" "}
            <code>NEXT_PUBLIC_SEPOLIA_ORACLE_REGISTRY</code>.
          </p>
        </form>

        {hasLoaded && reports.length === 0 && !error ? (
          <p className="empty-state">No reports found for this protocol.</p>
        ) : null}

        {reports.length > 0 ? (
          <div className="table-wrap">
            <table>
              <thead>
                <tr>
                  {TABLE_COLUMNS.map((column) => (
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
                    <td>{report.reason}</td>
                    <td>
                      <code>{report.reporter}</code>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        ) : null}
      </section>
    </main>
  );
}
