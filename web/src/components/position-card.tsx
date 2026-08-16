"use client";

import { useState } from "react";
import {
  useAccount,
  useWaitForTransactionReceipt,
  useWriteContract,
} from "wagmi";

import { atlasVaultAbi } from "@/lib/abi/atlasVault";
import { formatAmount, toNumber } from "@/lib/format";
import { VaultView } from "@/hooks/use-vault";

/** Position value, profit, the fee it would trigger, and the withdraw button. */
export function PositionCard({ vault }: { vault: VaultView }) {
  const { address } = useAccount();
  const [hash, setHash] = useState<`0x${string}` | undefined>();
  const { writeContractAsync, error, isPending, reset } = useWriteContract();
  const receipt = useWaitForTransactionReceipt({ hash });

  const hasPosition = vault.shares > 0n;
  const profit = toNumber(vault.exit.profit, vault.decimals);
  const basis = toNumber(vault.costBasis, vault.decimals);
  const gross = toNumber(vault.exit.gross, vault.decimals);
  const pnlPct = basis > 0 ? ((gross - basis) / basis) * 100 : 0;

  async function redeemAll() {
    if (!vault.address || !address || !hasPosition) return;
    reset();
    const txHash = await writeContractAsync({
      address: vault.address,
      abi: atlasVaultAbi,
      functionName: "redeem",
      args: [vault.shares, address, address],
    });
    setHash(txHash);
  }

  return (
    <div className="card space-y-4">
      <div className="flex items-start justify-between">
        <div>
          <p className="label">Your position</p>
          <p className="text-3xl font-bold">
            {formatAmount(vault.exit.gross, vault.decimals)}{" "}
            <span className="text-base font-medium muted">
              {vault.assetSymbol}
            </span>
          </p>
          <p className="text-xs muted">
            {formatAmount(vault.shares, vault.decimals, 4)} vault shares
          </p>
        </div>
        <div className="text-right">
          <p className="label">Profit so far</p>
          <p
            className="text-xl font-bold"
            style={{
              color: profit > 0 ? "var(--accent)" : "var(--foreground)",
            }}
          >
            {profit > 0 ? "+" : ""}
            {formatAmount(vault.exit.profit, vault.decimals)}{" "}
            {vault.assetSymbol}
          </p>
          <p className="text-xs muted">
            {basis > 0
              ? `${pnlPct >= 0 ? "+" : ""}${pnlPct.toFixed(2)}% vs deposits`
              : "No deposits yet"}
          </p>
        </div>
      </div>

      <dl className="grid grid-cols-2 gap-3 text-sm">
        <div className="card card-muted !p-3">
          <dt className="label">Deposited (cost basis)</dt>
          <dd className="mt-1 font-semibold">
            {formatAmount(vault.costBasis, vault.decimals)} {vault.assetSymbol}
          </dd>
        </div>
        <div className="card card-muted !p-3">
          <dt className="label">Platform fee if you exit now</dt>
          <dd className="mt-1 font-semibold">
            {formatAmount(vault.exit.fee, vault.decimals)} {vault.assetSymbol}
          </dd>
          <dd className="text-xs muted">
            {vault.profitFeeBps / 100}% of profit, nothing on principal
          </dd>
        </div>
      </dl>

      <div className="card card-muted !p-3 text-sm">
        <div className="flex items-center justify-between">
          <span className="muted">You would receive now</span>
          <span className="font-bold">
            {formatAmount(vault.exit.net, vault.decimals)} {vault.assetSymbol}
          </span>
        </div>
      </div>

      <button
        className="btn btn-ghost w-full"
        disabled={!hasPosition || isPending || receipt.isLoading}
        onClick={redeemAll}
      >
        {isPending || receipt.isLoading
          ? "Confirm in your wallet…"
          : "Withdraw everything"}
      </button>

      {vault.paused ? (
        <p className="text-xs" style={{ color: "var(--warn)" }}>
          The vault is paused, so new deposits are blocked. Withdrawals still
          work.
        </p>
      ) : null}
      {receipt.isSuccess ? (
        <p className="text-xs" style={{ color: "var(--accent)" }}>
          Withdrawn.{" "}
          <a
            className="underline"
            href={`${vault.explorer}/tx/${hash}`}
            target="_blank"
            rel="noreferrer"
          >
            View on explorer
          </a>
        </p>
      ) : null}
      {error ? (
        <p className="text-xs" style={{ color: "var(--danger)" }}>
          {error.message.split("\n")[0]}
        </p>
      ) : null}
    </div>
  );
}
