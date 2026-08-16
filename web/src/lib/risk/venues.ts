export type VenueKind = "lending" | "stable-lp";

export interface VenueRiskFactors {
  /** Contract maturity and audit/exploit history, 0 (best) .. 100 (worst). */
  smartContract: number;
  /** How reliably a large position can be exited in one block. */
  liquidity: number;
  /** Exposure to a stablecoin drifting off peg. */
  depeg: number;
  /** Reliance on oracles for solvency. */
  oracle: number;
  /** How much an admin key or DAO vote can change the rules. */
  governance: number;
}

export interface Venue {
  id: string;
  name: string;
  protocol: string;
  kind: VenueKind;
  /** Short, plain-language description of where the yield comes from. */
  yieldSource: string;
  /** What has to go wrong for a depositor to lose money here. */
  lossModes: string[];
  factors: VenueRiskFactors;
  docsUrl: string;
  /** Only true once the adapter has been deployed and whitelisted on-chain. */
  live: boolean;
}

/**
 * Venue catalogue. This is deliberately hand-curated: a venue only appears here after its adapter
 * has been written and reviewed, and only whitelisted adapters can ever hold vault funds on-chain.
 * The numbers below are conservative judgements, not market data, and they never come from an LLM.
 */
export const venues: Venue[] = [
  {
    id: "venus-supply",
    name: "Venus stablecoin supply",
    protocol: "Venus",
    kind: "lending",
    yieldSource:
      "Borrowers on Venus pay interest on the stablecoins you supply. Interest accrues into the vToken exchange rate block by block.",
    lossModes: [
      "A Venus contract exploit or bad-debt event leaves the market unable to repay suppliers.",
      "Utilisation spikes and withdrawals queue until borrowers repay.",
      "The supplied stablecoin loses its peg.",
    ],
    factors: {
      smartContract: 30,
      liquidity: 20,
      depeg: 25,
      oracle: 35,
      governance: 40,
    },
    docsUrl: "https://docs-v4.venus.io/",
    live: true,
  },
  {
    id: "pancake-stable-lp",
    name: "PancakeSwap stable LP",
    protocol: "PancakeSwap",
    kind: "stable-lp",
    yieldSource:
      "Swap fees on a stable/stable pool (e.g. USDT/USDC), plus CAKE farm rewards that are sold back into the vault asset on harvest.",
    lossModes: [
      "One side of the pair depegs, so the pool ends up holding mostly the weaker asset.",
      "A router or pool exploit.",
      "Entry and exit swaps cost fees, so a very short round trip can end slightly down.",
      "CAKE rewards fall and no longer cover the swap costs.",
    ],
    factors: {
      smartContract: 35,
      liquidity: 30,
      depeg: 55,
      oracle: 15,
      governance: 35,
    },
    docsUrl: "https://docs.pancakeswap.finance/",
    live: true,
  },
  {
    id: "vault-idle",
    name: "Idle in vault",
    protocol: "AtlasDefi",
    kind: "lending",
    yieldSource:
      "Nothing. Idle stablecoins sit in the vault so withdrawals can be served instantly.",
    lossModes: [
      "An AtlasDefi vault contract bug.",
      "The stablecoin itself depegs or is frozen.",
    ],
    factors: {
      smartContract: 20,
      liquidity: 0,
      depeg: 20,
      oracle: 0,
      governance: 15,
    },
    docsUrl: "https://github.com/tariqueakhter-max/AtlasDefi",
    live: true,
  },
];

export function venueById(id: string): Venue | undefined {
  return venues.find((venue) => venue.id === id);
}

/** Weighted 0..100 risk score. Higher is riskier. */
export function venueRiskScore(venue: Venue): number {
  const { smartContract, liquidity, depeg, oracle, governance } = venue.factors;
  const weighted =
    smartContract * 0.35 +
    depeg * 0.25 +
    liquidity * 0.15 +
    oracle * 0.15 +
    governance * 0.1;
  return Math.round(weighted);
}

export function riskLabel(
  score: number,
): "low" | "moderate" | "elevated" | "high" {
  if (score < 20) return "low";
  if (score < 32) return "moderate";
  if (score < 45) return "elevated";
  return "high";
}
