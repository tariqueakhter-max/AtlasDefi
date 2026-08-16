"use client";

import { useState } from "react";
import {
  useAccount,
  useWaitForTransactionReceipt,
  useWriteContract,
} from "wagmi";

import { atlasVaultAbi } from "@/lib/abi/atlasVault";
import { erc20Abi } from "@/lib/abi/erc20";
import { formatAmount, parseAmount } from "@/lib/format";
import { VaultView } from "@/hooks/use-vault";

export function DepositCard({
  vault,
  amount,
  onAmountChange,
}: {
  vault: VaultView;
  amount: string;
  onAmountChange: (value: string) => void;
}) {
  const { address } = useAccount();
  const [step, setStep] = useState<"idle" | "approving" | "depositing">("idle");
  const { writeContractAsync, error, reset } = useWriteContract();
  const [hash, setHash] = useState<`0x${string}` | undefined>();
  const receipt = useWaitForTransactionReceipt({ hash });

  const parsed = parseAmount(amount, vault.decimals);
  const needsApproval = parsed !== undefined && vault.allowance < parsed;
  const overWalletBalance =
    parsed !== undefined && parsed > vault.walletBalance;
  const overCap = parsed !== undefined && parsed > vault.maxDeposit;

  async function submit() {
    if (!parsed || !vault.address || !address || !vault.assetAddress) return;
    reset();

    try {
      if (needsApproval) {
        setStep("approving");
        const approvalHash = await writeContractAsync({
          address: vault.assetAddress,
          abi: erc20Abi,
          functionName: "approve",
          args: [vault.address, parsed],
        });
        setHash(approvalHash);
        return;
      }

      setStep("depositing");
      const depositHash = await writeContractAsync({
        address: vault.address,
        abi: atlasVaultAbi,
        functionName: "deposit",
        args: [parsed, address],
      });
      setHash(depositHash);
    } finally {
      setStep("idle");
    }
  }

  const busy = step !== "idle" || receipt.isLoading;
  const disabledReason = !address
    ? "Connect your wallet"
    : !vault.deployed
      ? "No vault on this network yet"
      : vault.paused
        ? "Deposits are paused by the guardian"
        : parsed === undefined
          ? "Enter an amount"
          : overWalletBalance
            ? "More than your wallet balance"
            : overCap
              ? `Above the current limit (${formatAmount(vault.maxDeposit, vault.decimals)} ${vault.assetSymbol})`
              : undefined;

  return (
    <div className="card space-y-3">
      <div className="flex items-center justify-between">
        <h3 className="font-bold">Deposit {vault.assetSymbol}</h3>
        <span className="text-xs muted">
          Wallet: {formatAmount(vault.walletBalance, vault.decimals)}{" "}
          {vault.assetSymbol}
        </span>
      </div>

      <div className="relative">
        <input
          className="input pr-20"
          inputMode="decimal"
          placeholder="0.00"
          value={amount}
          onChange={(event) => onAmountChange(event.target.value)}
        />
        <button
          className="absolute right-2 top-1/2 -translate-y-1/2 rounded-lg px-2 py-1 text-xs font-semibold"
          style={{ background: "var(--border)" }}
          onClick={() => {
            const max =
              vault.walletBalance < vault.maxDeposit
                ? vault.walletBalance
                : vault.maxDeposit;
            onAmountChange(
              formatAmount(max, vault.decimals, 6).replace(/,/g, ""),
            );
          }}
        >
          MAX
        </button>
      </div>

      <button
        className="btn btn-primary w-full"
        disabled={Boolean(disabledReason) || busy}
        onClick={submit}
      >
        {busy
          ? "Confirm in your wallet…"
          : needsApproval
            ? `Approve ${vault.assetSymbol}`
            : `Deposit ${vault.assetSymbol}`}
      </button>

      {disabledReason ? (
        <p className="text-xs muted">{disabledReason}</p>
      ) : null}
      {needsApproval && !disabledReason ? (
        <p className="text-xs muted">
          Two transactions: an allowance for exactly this amount, then the
          deposit itself.
        </p>
      ) : null}
      {receipt.isSuccess ? (
        <p className="text-xs" style={{ color: "var(--accent)" }}>
          Confirmed.{" "}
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
      <p className="text-xs muted">
        You are charged nothing to deposit. The 10% fee applies only to profit,
        only on the way out.
      </p>
    </div>
  );
}
