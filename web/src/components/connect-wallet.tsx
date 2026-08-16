"use client";

import { useAccount, useConnect, useDisconnect, useSwitchChain } from "wagmi";

import { chainNames, defaultChainId, deploymentFor } from "@/lib/config";

function shorten(address: string): string {
  return `${address.slice(0, 6)}…${address.slice(-4)}`;
}

export function ConnectWallet() {
  const { address, chainId, isConnected } = useAccount();
  const { connect, connectors, isPending } = useConnect();
  const { disconnect } = useDisconnect();
  const { switchChain } = useSwitchChain();

  // EIP-6963 discovery, so the list is whatever wallets the browser actually exposes.
  const wallet = connectors[0];
  const onSupportedChain = chainId !== undefined && chainId in chainNames;

  if (!isConnected) {
    if (!wallet) {
      return (
        <a
          className="btn btn-ghost"
          href="https://metamask.io/download/"
          target="_blank"
          rel="noreferrer"
        >
          Install a wallet
        </a>
      );
    }

    return (
      <button
        className="btn btn-primary"
        disabled={isPending}
        onClick={() => connect({ connector: wallet })}
      >
        {isPending ? "Connecting…" : `Connect ${wallet.name}`}
      </button>
    );
  }

  if (!onSupportedChain) {
    return (
      <button
        className="btn btn-primary"
        onClick={() => switchChain({ chainId: defaultChainId })}
      >
        Switch to {chainNames[defaultChainId]}
      </button>
    );
  }

  const deployment = deploymentFor(chainId);

  return (
    <div className="flex items-center gap-2">
      <a
        className="pill"
        href={`${deployment.explorer}/address/${address}`}
        target="_blank"
        rel="noreferrer"
      >
        <span
          className="h-2 w-2 rounded-full"
          style={{ background: "var(--accent)" }}
        />
        {address ? shorten(address) : ""}
      </a>
      <button className="btn btn-ghost" onClick={() => disconnect()}>
        Disconnect
      </button>
    </div>
  );
}
