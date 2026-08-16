import { createConfig, http } from "wagmi";
import { bsc, bscTestnet } from "wagmi/chains";

/**
 * Injected wallets only (MetaMask, Trust, Binance Wallet), discovered through EIP-6963 so we do
 * not pull in the whole connector bundle. WalletConnect needs a project id, so it is intentionally
 * left out until one is configured.
 */
export const wagmiConfig = createConfig({
  chains: [bscTestnet, bsc],
  multiInjectedProviderDiscovery: true,
  transports: {
    [bscTestnet.id]: http(process.env.NEXT_PUBLIC_RPC_BSC_TESTNET),
    [bsc.id]: http(process.env.NEXT_PUBLIC_RPC_BSC),
  },
  ssr: true,
});

declare module "wagmi" {
  interface Register {
    config: typeof wagmiConfig;
  }
}
