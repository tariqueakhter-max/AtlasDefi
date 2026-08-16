import {
  PROFIT_FEE_BPS,
  RiskProfile,
  portfolioRiskScore,
  profileById,
  scenarios,
  targetAllocation,
} from "../risk/profiles";
import { riskLabel, venueRiskScore, venues } from "../risk/venues";

export interface AdvisorRequest {
  question: string;
  profileId: string;
  /** Amount the user is considering depositing, in whole asset units. */
  amount?: number;
  assetSymbol?: string;
  chainName?: string;
}

export interface AdvisorFacts {
  profile: RiskProfile;
  riskScore: number;
  riskLabel: string;
  profitFeePct: number;
  allocation: {
    venue: string;
    protocol: string;
    percent: number;
    risk: number;
    why: string;
  }[];
  scenarios: {
    label: string;
    changePct: number;
    amountAfter?: number;
    description: string;
  }[];
  lossModes: string[];
  guarantees: string[];
}

/** Everything the advisor is allowed to reason about, derived only from the deterministic engine. */
export function buildFacts(request: AdvisorRequest): AdvisorFacts {
  const profile = profileById(request.profileId);
  const score = portfolioRiskScore(profile);

  return {
    profile,
    riskScore: score,
    riskLabel: riskLabel(score),
    profitFeePct: PROFIT_FEE_BPS / 100,
    allocation: targetAllocation(profile).map((allocation) => ({
      venue: allocation.venue.name,
      protocol: allocation.venue.protocol,
      percent: allocation.bps / 100,
      risk: allocation.riskScore,
      why: allocation.venue.yieldSource,
    })),
    scenarios: scenarios(profile).map((scenario) => ({
      label: scenario.label,
      changePct: scenario.changePct,
      description: scenario.description,
      amountAfter:
        request.amount === undefined
          ? undefined
          : Number(
              (request.amount * (1 + scenario.changePct / 100)).toFixed(2),
            ),
    })),
    lossModes: targetAllocation(profile).flatMap(
      (allocation) => allocation.venue.lossModes,
    ),
    guarantees: [
      "Deposits are not insured and there is no capital guarantee.",
      "The platform fee is 10% of realised profit only, taken at withdrawal; principal is never charged.",
      "Withdrawals stay open even when the vault is paused by the guardian.",
      "Funds can only ever sit in the vault or in an adapter that admin has whitelisted.",
      "AtlasDefi never holds your keys and can never move funds to an address you did not choose.",
    ],
  };
}

const SYSTEM_PROMPT = `You are the AtlasDefi risk advisor, embedded in a DeFi savings app on BNB Smart Chain.

Rules you must follow:
- Answer ONLY from the FACTS block. If the answer is not in it, say so and suggest what the user can check on-chain.
- Never invent APYs, TVL, addresses, audits or partnerships.
- Never promise safety, guaranteed returns, or that capital cannot be lost. Always name the downside.
- Never ask for a seed phrase or private key, and never tell the user to send funds anywhere.
- You give explanations, not instructions to trade. Keep it under 180 words, plain language, no jargon
  without a one-line explanation. Write for someone whose first DeFi deposit this is.`;

function factsBlock(facts: AdvisorFacts, request: AdvisorRequest): string {
  const symbol = request.assetSymbol ?? "USDT";
  const lines = [
    `network: ${request.chainName ?? "BSC Testnet"}`,
    `profile: ${facts.profile.name} — ${facts.profile.oneLiner}`,
    `blended risk score: ${facts.riskScore}/100 (${facts.riskLabel})`,
    `indicative net APR range: ${facts.profile.expectedNetAprPct[0]}–${facts.profile.expectedNetAprPct[1]}%`,
    `platform fee: ${facts.profitFeePct}% of realised profit at withdrawal, paid in ${symbol}; no fee on principal or on a loss`,
    `per-venue cap: ${facts.profile.maxVenueAllocationBps / 100}% of vault assets`,
    `idle buffer: ${facts.profile.targetIdleBps / 100}% kept in the vault for instant withdrawals`,
    request.amount
      ? `amount under consideration: ${request.amount} ${symbol}`
      : undefined,
    "",
    "target allocation:",
    ...facts.allocation.map(
      (item) =>
        `- ${item.percent}% ${item.venue} (${item.protocol}), venue risk ${item.risk}/100. ${item.why}`,
    ),
    "",
    "12-month scenarios (net of fee):",
    ...facts.scenarios.map(
      (item) =>
        `- ${item.label}: ${item.changePct >= 0 ? "+" : ""}${item.changePct}%${
          item.amountAfter !== undefined
            ? ` → ${item.amountAfter} ${symbol}`
            : ""
        }. ${item.description}`,
    ),
    "",
    "ways to lose money here:",
    ...facts.lossModes.map((mode) => `- ${mode}`),
    "",
    "platform guarantees and limits:",
    ...facts.guarantees.map((item) => `- ${item}`),
  ];

  return lines.filter((line) => line !== undefined).join("\n");
}

export function buildPrompts(request: AdvisorRequest, facts: AdvisorFacts) {
  return {
    system: SYSTEM_PROMPT,
    user: `FACTS\n${factsBlock(facts, request)}\n\nUSER QUESTION\n${request.question}`,
  };
}

type Intent =
  | "fee"
  | "risk"
  | "loss"
  | "withdraw"
  | "yield"
  | "how"
  | "custody"
  | "general";

function classify(question: string): Intent {
  const text = question.toLowerCase();
  if (/(fee|charge|commission|cost|cut)/.test(text)) return "fee";
  if (/(withdraw|redeem|take out|exit|lock)/.test(text)) return "withdraw";
  if (/(lose|loss|rug|hack|exploit|safe|risk)/.test(text))
    return /risk/.test(text) ? "risk" : "loss";
  if (/(apy|apr|yield|return|earn|profit|interest)/.test(text)) return "yield";
  if (/(how|work|where|allocate|invest|strategy)/.test(text)) return "how";
  if (/(key|custody|control|seed|wallet)/.test(text)) return "custody";
  return "general";
}

/**
 * Rule-based advisor used when no AI key is configured, and as the fallback whenever a provider call
 * fails. It is intentionally the same content the model is grounded on, so answers never diverge.
 */
export function deterministicAnswer(
  request: AdvisorRequest,
  facts: AdvisorFacts,
): string {
  const symbol = request.assetSymbol ?? "USDT";
  const severe = facts.scenarios.reduce<
    AdvisorFacts["scenarios"][number] | undefined
  >(
    (worst, scenario) =>
      worst === undefined || scenario.changePct < worst.changePct
        ? scenario
        : worst,
    undefined,
  );
  const expected = facts.scenarios[0];
  const allocationText = facts.allocation
    .map((item) => `${item.percent}% ${item.venue}`)
    .join(", ");

  switch (classify(request.question)) {
    case "fee":
      return [
        `The platform fee is ${facts.profitFeePct}% of your realised profit, taken only when you withdraw and paid in ${symbol}.`,
        `If you deposit 1,000 ${symbol} and withdraw 1,080 ${symbol} of value, the fee is 8 ${symbol} — you keep 1,072 ${symbol}.`,
        `If you are flat or down, the fee is zero: your principal is never charged, and losses are never taxed.`,
        `Venue-level costs still apply: lending has none, LP entry and exit pay a pool swap fee.`,
      ].join(" ");
    case "withdraw":
      return [
        `You can withdraw at any time — there is no lock-up, and withdrawals keep working even if the guardian pauses new deposits.`,
        `${facts.profile.targetIdleBps / 100}% of the vault is kept idle for instant exits; beyond that the vault pulls from ${allocationText} in order.`,
        `If a venue is temporarily illiquid the transaction reverts rather than paying you out at a bad price, and you can retry or ask for a partial amount.`,
        `On the way out you pay ${facts.profitFeePct}% of profit only.`,
      ].join(" ");
    case "risk":
    case "loss":
      return [
        `This is not a savings account: you can lose money, and AtlasDefi does not guarantee your capital.`,
        `${facts.profile.name} scores ${facts.riskScore}/100 (${facts.riskLabel}) across ${allocationText}.`,
        severe
          ? `The worst case we model is ${severe.label.toLowerCase()}: ${severe.changePct}%${
              severe.amountAfter !== undefined
                ? `, leaving ${severe.amountAfter} ${symbol}`
                : ""
            }.`
          : "",
        `The main ways that happens: ${facts.lossModes.slice(0, 3).join(" ")}`,
        `What limits it: a per-venue cap of ${facts.profile.maxVenueAllocationBps / 100}%, only whitelisted adapters, and a guardian that can pull everything back into the vault.`,
      ]
        .filter(Boolean)
        .join(" ");
    case "yield":
      return [
        `Indicative net APR for ${facts.profile.name} is ${facts.profile.expectedNetAprPct[0]}–${facts.profile.expectedNetAprPct[1]}% after the ${facts.profitFeePct}% profit fee. Nothing here is fixed or promised.`,
        `It comes from real borrowers and traders: ${facts.allocation.map((item) => item.why).join(" ")}`,
        expected
          ? `In a normal year that is about ${expected.changePct}%.`
          : "",
        `In a bad year it is negative — see the scenario table next to this answer.`,
      ]
        .filter(Boolean)
        .join(" ");
    case "how":
      return [
        `You deposit ${symbol} into an ERC-4626 vault and receive vault shares that track your slice of it.`,
        `The vault only ever routes funds to adapters that admin has whitelisted; today the ${facts.profile.name} target is ${allocationText}.`,
        `Yield accrues into the share price, so you do nothing after depositing.`,
        `You withdraw whenever you want and pay ${facts.profitFeePct}% of profit at that point.`,
      ].join(" ");
    case "custody":
      return [
        `You keep custody the whole time: your wallet signs the deposit and the withdrawal, and the vault can only send funds back to the depositor.`,
        `AtlasDefi has no key that can move your money to a third-party address, and the advisor you are talking to cannot sign anything.`,
        `Admin can whitelist venues and pause the vault, and the guardian can only pull funds back into the vault.`,
        `Never share a seed phrase with anyone, including this app.`,
      ].join(" ");
    default:
      return [
        `${facts.profile.name}: ${facts.profile.oneLiner}`,
        `Target allocation is ${allocationText}, blended risk ${facts.riskScore}/100 (${facts.riskLabel}), indicative net APR ${facts.profile.expectedNetAprPct[0]}–${facts.profile.expectedNetAprPct[1]}% after the ${facts.profitFeePct}% profit fee.`,
        `You can withdraw any time and you can lose money — the scenario table shows the downside we model.`,
        `Ask me about fees, withdrawals, where the yield comes from, or what happens if a protocol is exploited.`,
      ].join(" ");
  }
}

export const advisorVenueCount = venues.filter((venue) => venue.live).length;
export const advisorVenueScores = venues.map((venue) => ({
  id: venue.id,
  score: venueRiskScore(venue),
}));
