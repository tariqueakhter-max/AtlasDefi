"use client";

import { useAccount, useReadContract, useReadContracts } from "wagmi";

import { atlasVaultAbi } from "@/lib/abi/atlasVault";
import { erc20Abi } from "@/lib/abi/erc20";
import { deploymentFor } from "@/lib/config";

export interface VaultView {
  /** False when no vault address is configured for the connected chain. */
  deployed: boolean;
  address: `0x${string}` | undefined;
  explorer: string;
  profileId: string;
  isLoading: boolean;
  refetch: () => void;

  assetAddress: `0x${string}` | undefined;
  assetSymbol: string;
  decimals: number;
  profitFeeBps: number;
  paused: boolean;
  riskProfile: string;

  totalAssets: bigint;
  idleAssets: bigint;
  depositCap: bigint;
  maxDeposit: bigint;

  walletBalance: bigint;
  allowance: bigint;
  shares: bigint;
  costBasis: bigint;
  /** previewExit(holder, allShares): gross value, profit, fee, and net payout. */
  exit: { gross: bigint; profit: bigint; fee: bigint; net: bigint };
}

const ZERO_EXIT = { gross: 0n, profit: 0n, fee: 0n, net: 0n };

export function useVault(): VaultView {
  const { address: account, chainId } = useAccount();
  const deployment = deploymentFor(chainId);
  const vault = deployment.address;
  const holder = account ?? "0x0000000000000000000000000000000000000000";

  const vaultContract = { address: vault, abi: atlasVaultAbi } as const;

  const core = useReadContracts({
    query: { enabled: Boolean(vault) },
    contracts: [
      { ...vaultContract, functionName: "asset" },
      { ...vaultContract, functionName: "decimals" },
      { ...vaultContract, functionName: "totalAssets" },
      { ...vaultContract, functionName: "idleAssets" },
      { ...vaultContract, functionName: "depositCap" },
      { ...vaultContract, functionName: "profitFeeBps" },
      { ...vaultContract, functionName: "paused" },
      { ...vaultContract, functionName: "riskProfile" },
      { ...vaultContract, functionName: "maxDeposit", args: [holder] },
      { ...vaultContract, functionName: "balanceOf", args: [holder] },
      { ...vaultContract, functionName: "costBasis", args: [holder] },
    ],
  });

  const assetAddress = core.data?.[0]?.result as `0x${string}` | undefined;
  const shares = (core.data?.[9]?.result as bigint | undefined) ?? 0n;

  const assetContract = { address: assetAddress, abi: erc20Abi } as const;
  const assetReads = useReadContracts({
    query: { enabled: Boolean(assetAddress && vault) },
    contracts: [
      { ...assetContract, functionName: "symbol" },
      { ...assetContract, functionName: "balanceOf", args: [holder] },
      { ...assetContract, functionName: "allowance", args: [holder, vault!] },
    ],
  });

  const exitPreview = useReadContract({
    ...vaultContract,
    functionName: "previewExit",
    args: [holder, shares],
    query: { enabled: Boolean(vault && shares > 0n) },
  });

  const preview = exitPreview.data as
    | readonly [bigint, bigint, bigint, bigint]
    | undefined;

  return {
    deployed: Boolean(vault),
    address: vault,
    explorer: deployment.explorer,
    profileId: deployment.profileId,
    isLoading: core.isLoading || assetReads.isLoading,
    refetch: () => {
      void core.refetch();
      void assetReads.refetch();
      void exitPreview.refetch();
    },

    assetAddress,
    assetSymbol:
      (assetReads.data?.[0]?.result as string | undefined) ??
      deployment.assetSymbol,
    decimals: Number((core.data?.[1]?.result as number | undefined) ?? 18),
    profitFeeBps: Number(
      (core.data?.[5]?.result as bigint | undefined) ?? 1000n,
    ),
    paused: Boolean(core.data?.[6]?.result ?? false),
    riskProfile:
      (core.data?.[7]?.result as string | undefined) ?? deployment.profileId,

    totalAssets: (core.data?.[2]?.result as bigint | undefined) ?? 0n,
    idleAssets: (core.data?.[3]?.result as bigint | undefined) ?? 0n,
    depositCap: (core.data?.[4]?.result as bigint | undefined) ?? 0n,
    maxDeposit: (core.data?.[8]?.result as bigint | undefined) ?? 0n,

    walletBalance: (assetReads.data?.[1]?.result as bigint | undefined) ?? 0n,
    allowance: (assetReads.data?.[2]?.result as bigint | undefined) ?? 0n,
    shares,
    costBasis: (core.data?.[10]?.result as bigint | undefined) ?? 0n,
    exit: preview
      ? {
          gross: preview[0],
          profit: preview[1],
          fee: preview[2],
          net: preview[3],
        }
      : ZERO_EXIT,
  };
}
