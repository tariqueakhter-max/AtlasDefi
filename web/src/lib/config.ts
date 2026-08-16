import { bsc, bscTestnet } from "wagmi/chains";

export type SupportedChainId = typeof bsc.id | typeof bscTestnet.id;

export interface VaultDeployment {
  chainId: SupportedChainId;
  /** Vault contract address, or `undefined` when the chain has no deployment yet. */
  address: `0x${string}` | undefined;
  assetSymbol: string;
  /** Risk profile the vault was deployed with, one of the ids in `lib/risk/profiles`. */
  profileId: string;
  explorer: string;
}

function optionalAddress(value: string | undefined): `0x${string}` | undefined {
  if (!value) return undefined;
  const trimmed = value.trim();
  return /^0x[0-9a-fA-F]{40}$/.test(trimmed)
    ? (trimmed as `0x${string}`)
    : undefined;
}

export const deployments: Record<SupportedChainId, VaultDeployment> = {
  [bscTestnet.id]: {
    chainId: bscTestnet.id,
    address: optionalAddress(process.env.NEXT_PUBLIC_VAULT_ADDRESS_BSC_TESTNET),
    assetSymbol: process.env.NEXT_PUBLIC_ASSET_SYMBOL_BSC_TESTNET ?? "USDT",
    profileId: process.env.NEXT_PUBLIC_VAULT_PROFILE_BSC_TESTNET ?? "guard",
    explorer: "https://testnet.bscscan.com",
  },
  [bsc.id]: {
    chainId: bsc.id,
    address: optionalAddress(process.env.NEXT_PUBLIC_VAULT_ADDRESS_BSC),
    assetSymbol: process.env.NEXT_PUBLIC_ASSET_SYMBOL_BSC ?? "USDT",
    profileId: process.env.NEXT_PUBLIC_VAULT_PROFILE_BSC ?? "guard",
    explorer: "https://bscscan.com",
  },
};

/** BSC testnet until a mainnet vault is deployed and audited. */
export const defaultChainId: SupportedChainId = bscTestnet.id;

export function deploymentFor(chainId: number | undefined): VaultDeployment {
  if (chainId === bsc.id || chainId === bscTestnet.id)
    return deployments[chainId];
  return deployments[defaultChainId];
}

export const chainNames: Record<SupportedChainId, string> = {
  [bsc.id]: "BNB Smart Chain",
  [bscTestnet.id]: "BSC Testnet",
};
