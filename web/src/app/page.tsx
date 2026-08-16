import Link from "next/link";

import { profiles, portfolioRiskScore } from "@/lib/risk/profiles";
import { venues, venueRiskScore } from "@/lib/risk/venues";

const steps = [
  {
    title: "Answer five questions",
    body: "We ask about your horizon, how you would react to a 10% drop, and how much of your savings this is. Cautious answers pin you to the most conservative profile.",
  },
  {
    title: "Deposit a stablecoin",
    body: "USDT or USDC goes into an ERC-4626 vault. You get vault shares; the vault routes funds only to venues that have a reviewed, whitelisted adapter.",
  },
  {
    title: "Yield accrues by itself",
    body: "Lending interest and pool fees compound into the share price. No claiming, no rebalancing, no dashboards to babysit.",
  },
  {
    title: "Withdraw whenever",
    body: "No lock-up. The platform fee is 10% of your profit at that moment, paid in the vault's stablecoin. If you are flat or down, you pay nothing.",
  },
];

export default function LandingPage() {
  return (
    <div className="space-y-16">
      <section className="pt-8">
        <span className="pill" style={{ color: "var(--accent)" }}>
          BSC testnet · unaudited · single-owner admin
        </span>
        <h1 className="mt-5 max-w-3xl text-4xl font-bold leading-tight tracking-tight sm:text-5xl">
          Automated stablecoin yield on BNB Smart Chain, with the risk spelled
          out.
        </h1>
        <p className="mt-4 max-w-2xl text-lg muted">
          AtlasDefi puts your stablecoins to work in Venus lending and
          PancakeSwap stable pools, keeps hard caps on every venue, and explains
          what you are exposed to before you deposit. We will not tell you it is
          risk-free — we will show you exactly how you could lose money.
        </p>
        <div className="mt-7 flex flex-wrap gap-3">
          <Link href="/vault" className="btn btn-primary">
            Start with five questions
          </Link>
          <a
            className="btn btn-ghost"
            href="https://github.com/tariqueakhter-max/AtlasDefi"
            target="_blank"
            rel="noreferrer"
          >
            Read the contracts
          </a>
        </div>
      </section>

      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {steps.map((step, index) => (
          <div key={step.title} className="card">
            <span className="label">Step {index + 1}</span>
            <h3 className="mt-2 font-bold">{step.title}</h3>
            <p className="mt-1.5 text-sm muted">{step.body}</p>
          </div>
        ))}
      </section>

      <section>
        <h2 className="text-2xl font-bold tracking-tight">
          Three profiles, hard caps in the contract
        </h2>
        <p className="mt-1 text-sm muted">
          A profile is not a marketing label: it sets the per-venue cap and the
          idle buffer that the vault enforces on-chain.
        </p>
        <div className="mt-5 grid gap-4 md:grid-cols-3">
          {profiles.map((profile) => (
            <div key={profile.id} className="card">
              <div className="flex items-center justify-between">
                <h3 className="font-bold">{profile.name}</h3>
                <span className="pill muted">
                  risk {portfolioRiskScore(profile)}/100
                </span>
              </div>
              <p className="mt-2 text-sm muted">{profile.oneLiner}</p>
              <dl className="mt-4 space-y-1.5 text-sm">
                <div className="flex justify-between">
                  <dt className="muted">Indicative net APR</dt>
                  <dd>
                    {profile.expectedNetAprPct[0]}–
                    {profile.expectedNetAprPct[1]}%
                  </dd>
                </div>
                <div className="flex justify-between">
                  <dt className="muted">Stress case</dt>
                  <dd style={{ color: "var(--warn)" }}>
                    −{profile.stressDrawdownPct}%
                  </dd>
                </div>
                <div className="flex justify-between">
                  <dt className="muted">If a venue is exploited</dt>
                  <dd style={{ color: "var(--danger)" }}>
                    −{profile.worstCaseVenueLossPct}%
                  </dd>
                </div>
              </dl>
            </div>
          ))}
        </div>
      </section>

      <section>
        <h2 className="text-2xl font-bold tracking-tight">
          Every venue, and how it could cost you
        </h2>
        <div className="mt-5 grid gap-4 md:grid-cols-3">
          {venues.map((venue) => (
            <div key={venue.id} className="card">
              <div className="flex items-center justify-between">
                <h3 className="font-bold">{venue.name}</h3>
                <span className="pill muted">{venueRiskScore(venue)}/100</span>
              </div>
              <p className="mt-2 text-sm muted">{venue.yieldSource}</p>
              <p className="mt-3 label">How you lose money here</p>
              <ul className="mt-1.5 space-y-1 text-xs muted">
                {venue.lossModes.map((mode) => (
                  <li key={mode}>· {mode}</li>
                ))}
              </ul>
            </div>
          ))}
        </div>
      </section>

      <section className="card">
        <h2 className="text-xl font-bold">What AtlasDefi will never do</h2>
        <ul className="mt-3 grid gap-2 text-sm muted sm:grid-cols-2">
          <li>
            · Hold your keys, or move funds to an address you did not choose.
          </li>
          <li>· Charge a fee on your principal, or on a loss.</li>
          <li>
            · Let an LLM decide where your money goes — caps are code, not
            prompts.
          </li>
          <li>
            · Route funds to a protocol that has not been whitelisted by admin.
          </li>
          <li>· Block withdrawals when the vault is paused.</li>
          <li>
            · Claim your capital is protected or your yield is guaranteed.
          </li>
        </ul>
      </section>
    </div>
  );
}
