import { Venue, venueRiskScore, venues } from "./venues";

export interface RiskProfile {
  id: "guard" | "balance" | "growth";
  name: string;
  oneLiner: string;
  /** Venues scoring above this are excluded from the profile entirely. */
  maxVenueRisk: number;
  /** Hard cap on a single venue, in basis points of vault assets. */
  maxVenueAllocationBps: number;
  /** Share of assets kept idle in the vault so withdrawals are instant. */
  targetIdleBps: number;
  /** Indicative net APR range after the 10% profit fee, in percent. */
  expectedNetAprPct: [number, number];
  /** Our own estimate of a bad-but-plausible 12-month drawdown, in percent. */
  stressDrawdownPct: number;
  /** Loss if the single worst venue in the profile went to zero. */
  worstCaseVenueLossPct: number;
}

export const profiles: RiskProfile[] = [
  {
    id: "guard",
    name: "Guard",
    oneLiner:
      "Lending only, biggest liquidity buffer. The most boring option on purpose.",
    maxVenueRisk: 30,
    maxVenueAllocationBps: 8_000,
    targetIdleBps: 2_000,
    expectedNetAprPct: [2, 5],
    stressDrawdownPct: 2,
    worstCaseVenueLossPct: 80,
  },
  {
    id: "balance",
    name: "Balance",
    oneLiner:
      "Lending plus a capped slice of stable-pair LP fees and farm rewards.",
    maxVenueRisk: 40,
    maxVenueAllocationBps: 6_000,
    targetIdleBps: 1_000,
    expectedNetAprPct: [4, 9],
    stressDrawdownPct: 6,
    worstCaseVenueLossPct: 60,
  },
  {
    id: "growth",
    name: "Growth",
    oneLiner:
      "Same whitelisted venues, more weight on LP and farm rewards. Highest variance.",
    maxVenueRisk: 48,
    maxVenueAllocationBps: 5_000,
    targetIdleBps: 500,
    expectedNetAprPct: [6, 14],
    stressDrawdownPct: 12,
    worstCaseVenueLossPct: 50,
  },
];

export const defaultProfile = profiles[0];

export function profileById(id: string | undefined): RiskProfile {
  return profiles.find((profile) => profile.id === id) ?? defaultProfile;
}

export interface Allocation {
  venue: Venue;
  bps: number;
  riskScore: number;
}

/**
 * Deterministic target allocation for a profile.
 *
 * Rules, in order: drop venues the profile is not allowed to touch, reserve the idle buffer, then
 * split the rest by inverse risk score, and finally clamp every venue to the profile cap. Anything
 * left over after clamping stays idle. This function — not an LLM — is what the UI shows and what
 * the strategist is expected to follow, and the vault re-checks its own caps on-chain regardless.
 */
export function targetAllocation(profile: RiskProfile): Allocation[] {
  const idle = venues.find((venue) => venue.id === "vault-idle");
  const eligible = venues.filter(
    (venue) =>
      venue.live &&
      venue.id !== "vault-idle" &&
      venueRiskScore(venue) <= profile.maxVenueRisk,
  );

  const deployableBps = 10_000 - profile.targetIdleBps;
  const weights = eligible.map(
    (venue) => 1 / Math.max(venueRiskScore(venue), 1),
  );
  const weightSum = weights.reduce((sum, weight) => sum + weight, 0);

  let assigned = 0;
  const allocations: Allocation[] = eligible.map((venue, index) => {
    const raw =
      weightSum === 0
        ? 0
        : Math.round((weights[index] / weightSum) * deployableBps);
    const bps = Math.min(raw, profile.maxVenueAllocationBps);
    assigned += bps;
    return { venue, bps, riskScore: venueRiskScore(venue) };
  });

  if (idle) {
    allocations.push({
      venue: idle,
      bps: 10_000 - assigned,
      riskScore: venueRiskScore(idle),
    });
  }

  return allocations
    .filter((allocation) => allocation.bps > 0)
    .sort((a, b) => b.bps - a.bps);
}

/** Blended risk score of a profile's target allocation, 0..100. */
export function portfolioRiskScore(profile: RiskProfile): number {
  const allocations = targetAllocation(profile);
  const total =
    allocations.reduce((sum, allocation) => sum + allocation.bps, 0) || 1;
  const blended = allocations.reduce(
    (sum, allocation) => sum + allocation.riskScore * (allocation.bps / total),
    0,
  );
  return Math.round(blended);
}

export interface Scenario {
  id: "expected" | "flat" | "stress" | "severe";
  label: string;
  description: string;
  /** Change in the deposit after 12 months, in percent, net of the profit fee. */
  changePct: number;
}

export const PROFIT_FEE_BPS = 1_000;

/**
 * Twelve-month scenarios, gross yield already reduced by the profit fee. Downside cases are shown
 * with the same prominence as upside ones: there is no capital guarantee anywhere in this product.
 */
export function scenarios(profile: RiskProfile): Scenario[] {
  const [low, high] = profile.expectedNetAprPct;
  const mid = (low + high) / 2;

  return [
    {
      id: "expected",
      label: "Venues behave normally",
      description: "Lending rates and pool fees stay near their recent ranges.",
      changePct: Number(mid.toFixed(2)),
    },
    {
      id: "flat",
      label: "Yields collapse",
      description:
        "Borrowing demand and farm rewards dry up, so the position roughly treads water.",
      changePct: 0,
    },
    {
      id: "stress",
      label: "Stress: brief depeg or bad debt",
      description:
        "A stablecoin wobbles or a venue takes a small loss. AtlasDefi's guardian pauses and pulls funds back to the vault.",
      changePct: -profile.stressDrawdownPct,
    },
    {
      id: "severe",
      label: "Severe: a venue is exploited",
      description: `The largest venue in this profile fails and most of what is deployed there is unrecoverable. Caps limit this to about ${profile.worstCaseVenueLossPct}% of the position.`,
      changePct: -profile.worstCaseVenueLossPct,
    },
  ];
}

export function projectAmount(amount: number, changePct: number): number {
  return amount * (1 + changePct / 100);
}
