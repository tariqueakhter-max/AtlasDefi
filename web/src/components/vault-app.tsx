"use client";

import { useMemo, useState } from "react";
import { useAccount } from "wagmi";

import { Advisor } from "@/components/advisor";
import { DepositCard } from "@/components/deposit-card";
import { PositionCard } from "@/components/position-card";
import { RiskQuiz } from "@/components/risk-quiz";
import {
  AllocationTable,
  ProfilePicker,
  ScenarioTable,
} from "@/components/risk-panels";
import { useVault } from "@/hooks/use-vault";
import { chainNames, defaultChainId } from "@/lib/config";
import { formatAmount } from "@/lib/format";
import { RiskProfile, profileById } from "@/lib/risk/profiles";

type Stage = "quiz" | "review";

export function VaultApp() {
  const { chainId, isConnected } = useAccount();
  const vault = useVault();

  const [stage, setStage] = useState<Stage>("quiz");
  const [profile, setProfile] = useState<RiskProfile>(
    profileById(vault.profileId),
  );
  const [lockedReasons, setLockedReasons] = useState<string[]>([]);
  const [amount, setAmount] = useState("");

  const amountAsNumber = useMemo(() => {
    const parsed = Number(amount.replace(/,/g, ""));
    return Number.isFinite(parsed) && parsed > 0 ? parsed : 0;
  }, [amount]);

  const chainName =
    chainNames[(chainId as keyof typeof chainNames) ?? defaultChainId] ??
    "BSC Testnet";

  return (
    <div className="space-y-6">
      <section className="flex flex-wrap items-end justify-between gap-4">
        <div>
          <h1 className="text-2xl font-bold tracking-tight">
            Your AtlasDefi vault
          </h1>
          <p className="text-sm muted">
            {vault.deployed
              ? `${chainName} · ${formatAmount(vault.totalAssets, vault.decimals)} ${vault.assetSymbol} deposited · ${formatAmount(vault.idleAssets, vault.decimals)} instantly available`
              : `No vault is deployed on ${chainName} yet. Everything below still works: risk profiles, projections and the advisor are computed locally.`}
          </p>
        </div>
        {stage === "review" ? (
          <button className="btn btn-ghost" onClick={() => setStage("quiz")}>
            Redo the questions
          </button>
        ) : null}
      </section>

      {stage === "quiz" ? (
        <RiskQuiz
          onComplete={(suggested, reasons) => {
            setProfile(suggested);
            setLockedReasons(reasons);
            setStage("review");
          }}
        />
      ) : (
        <div className="space-y-6">
          <ProfilePicker
            selected={profile}
            onSelect={setProfile}
            locked={lockedReasons}
          />

          {lockedReasons.length > 0 ? (
            <div
              className="card !p-4 text-sm"
              style={{ borderColor: "var(--warn)" }}
            >
              <p className="font-semibold" style={{ color: "var(--warn)" }}>
                We are keeping you on Guard
              </p>
              <ul className="mt-1 list-disc pl-5 text-xs muted">
                {lockedReasons.map((reason) => (
                  <li key={reason}>{reason}</li>
                ))}
              </ul>
              <p className="mt-2 text-xs muted">
                Money you might need soon, or money you cannot afford to lose,
                does not belong in a higher-variance profile — or arguably in
                DeFi at all.
              </p>
            </div>
          ) : null}

          <div className="grid gap-4 lg:grid-cols-2">
            <AllocationTable profile={profile} />
            <ScenarioTable
              profile={profile}
              amount={amountAsNumber}
              symbol={vault.assetSymbol}
            />
          </div>

          <div className="grid gap-4 lg:grid-cols-2">
            <DepositCard
              vault={vault}
              amount={amount}
              onAmountChange={setAmount}
            />
            {isConnected && vault.shares > 0n ? (
              <PositionCard vault={vault} />
            ) : (
              <div className="card space-y-2">
                <h3 className="font-bold">Your position</h3>
                <p className="text-sm muted">
                  Nothing deposited yet. Once you deposit, this panel shows your
                  value, your profit, the exact platform fee a withdrawal would
                  trigger, and what you would receive.
                </p>
                <ul className="mt-2 space-y-1 text-xs muted">
                  <li>· No lock-up: withdraw whenever you want.</li>
                  <li>
                    · Fee is {vault.profitFeeBps / 100}% of profit only — never
                    your principal.
                  </li>
                  <li>
                    · Withdrawals keep working even if deposits are paused.
                  </li>
                </ul>
              </div>
            )}
          </div>

          <Advisor
            profile={profile}
            amount={amountAsNumber}
            assetSymbol={vault.assetSymbol}
            chainName={chainName}
          />
        </div>
      )}
    </div>
  );
}
