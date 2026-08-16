"use client";

import {
  RiskProfile,
  portfolioRiskScore,
  profiles,
  scenarios,
  targetAllocation,
} from "@/lib/risk/profiles";
import { riskLabel } from "@/lib/risk/venues";
import { formatPercent } from "@/lib/format";

const labelColor: Record<string, string> = {
  low: "var(--accent)",
  moderate: "var(--accent)",
  elevated: "var(--warn)",
  high: "var(--danger)",
};

export function RiskBadge({ score }: { score: number }) {
  const label = riskLabel(score);
  return (
    <span className="pill" style={{ color: labelColor[label] }}>
      risk {score}/100 · {label}
    </span>
  );
}

export function ProfilePicker({
  selected,
  onSelect,
  locked,
}: {
  selected: RiskProfile;
  onSelect: (profile: RiskProfile) => void;
  locked?: string[];
}) {
  return (
    <div className="grid gap-3 md:grid-cols-3">
      {profiles.map((profile) => {
        const isSelected = profile.id === selected.id;
        const isLocked = Boolean(locked?.length) && profile.id !== "guard";
        return (
          <button
            key={profile.id}
            disabled={isLocked}
            onClick={() => onSelect(profile)}
            className="card text-left transition disabled:opacity-45"
            style={
              isSelected ? { borderColor: "var(--accent-strong)" } : undefined
            }
          >
            <div className="flex items-center justify-between">
              <p className="font-bold">{profile.name}</p>
              <RiskBadge score={portfolioRiskScore(profile)} />
            </div>
            <p className="mt-2 text-sm muted">{profile.oneLiner}</p>
            <dl className="mt-3 space-y-1 text-xs">
              <div className="flex justify-between">
                <dt className="muted">Indicative net APR</dt>
                <dd>
                  {profile.expectedNetAprPct[0]}–{profile.expectedNetAprPct[1]}%
                </dd>
              </div>
              <div className="flex justify-between">
                <dt className="muted">Stress case</dt>
                <dd style={{ color: "var(--warn)" }}>
                  −{profile.stressDrawdownPct}%
                </dd>
              </div>
              <div className="flex justify-between">
                <dt className="muted">Cap per venue</dt>
                <dd>{profile.maxVenueAllocationBps / 100}%</dd>
              </div>
            </dl>
            {isLocked ? (
              <p className="mt-3 text-xs" style={{ color: "var(--warn)" }}>
                Locked by your answers
              </p>
            ) : null}
          </button>
        );
      })}
    </div>
  );
}

export function AllocationTable({ profile }: { profile: RiskProfile }) {
  const allocations = targetAllocation(profile);

  return (
    <div className="card">
      <div className="flex items-center justify-between">
        <h3 className="font-bold">Where your money goes</h3>
        <RiskBadge score={portfolioRiskScore(profile)} />
      </div>
      <p className="mt-1 text-xs muted">
        Targets are enforced twice: the vault rejects an allocation above its
        on-chain cap, and only adapters admin has whitelisted can hold funds at
        all.
      </p>
      <ul className="mt-4 space-y-3">
        {allocations.map((allocation) => (
          <li key={allocation.venue.id}>
            <div className="flex items-baseline justify-between text-sm">
              <span className="font-semibold">{allocation.venue.name}</span>
              <span>{allocation.bps / 100}%</span>
            </div>
            <div
              className="mt-1.5 h-2 w-full overflow-hidden rounded-full"
              style={{ background: "var(--surface-2)" }}
            >
              <div
                className="h-full rounded-full"
                style={{
                  width: `${allocation.bps / 100}%`,
                  background: "var(--accent-strong)",
                }}
              />
            </div>
            <p className="mt-1.5 text-xs muted">
              {allocation.venue.yieldSource}
            </p>
          </li>
        ))}
      </ul>
    </div>
  );
}

export function ScenarioTable({
  profile,
  amount,
  symbol,
}: {
  profile: RiskProfile;
  amount: number;
  symbol: string;
}) {
  const rows = scenarios(profile);

  return (
    <div className="card">
      <h3 className="font-bold">
        {`What ${amount > 0 ? `${amount.toLocaleString("en-US")} ${symbol}` : `your ${symbol} deposit`} could look like in a year`}
      </h3>
      <p className="mt-1 text-xs muted">
        Our own estimates, net of the 10% profit fee. Downside cases are as real
        as the upside one: there is no capital guarantee.
      </p>
      <table className="mt-4 w-full text-sm">
        <tbody>
          {rows.map((row) => {
            const after = amount * (1 + row.changePct / 100);
            const negative = row.changePct < 0;
            return (
              <tr
                key={row.id}
                className="border-t align-top"
                style={{ borderColor: "var(--border)" }}
              >
                <td className="py-3 pr-3">
                  <p className="font-semibold">{row.label}</p>
                  <p className="text-xs muted">{row.description}</p>
                </td>
                <td
                  className="py-3 text-right font-semibold"
                  style={{
                    color: negative ? "var(--danger)" : "var(--accent)",
                  }}
                >
                  {formatPercent(row.changePct)}
                  {amount > 0 ? (
                    <div className="text-xs font-normal muted">
                      {after.toLocaleString("en-US", {
                        maximumFractionDigits: 2,
                      })}{" "}
                      {symbol}
                    </div>
                  ) : null}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
    </div>
  );
}
