import type { Metadata } from "next";
import Link from "next/link";

import { ConnectWallet } from "@/components/connect-wallet";
import "./globals.css";
import { Providers } from "./providers";

export const metadata: Metadata = {
  title: "AtlasDefi — automated stablecoin yield on BNB Smart Chain",
  description:
    "Deposit stablecoins, let AtlasDefi route them to whitelisted BSC lending and stable-LP venues, and see the risk in plain language before you commit.",
};

export default function RootLayout({
  children,
}: Readonly<{ children: React.ReactNode }>) {
  return (
    <html lang="en">
      <body className="antialiased">
        <Providers>
          <div className="mx-auto flex min-h-screen w-full max-w-6xl flex-col px-5">
            <header className="flex items-center justify-between gap-4 py-6">
              <Link href="/" className="flex items-center gap-2.5">
                <span
                  className="grid h-9 w-9 place-items-center rounded-xl text-sm font-black"
                  style={{
                    background: "var(--accent-strong)",
                    color: "#04120c",
                  }}
                >
                  A
                </span>
                <span className="text-lg font-bold tracking-tight">
                  AtlasDefi
                </span>
              </Link>
              <nav className="flex items-center gap-3 text-sm">
                <Link href="/vault" className="btn btn-ghost">
                  Open app
                </Link>
                <ConnectWallet />
              </nav>
            </header>

            <main className="flex-1 pb-16">{children}</main>

            <footer
              className="border-t py-6 text-xs muted"
              style={{ borderColor: "var(--border)" }}
            >
              <p>
                AtlasDefi is unaudited software on BSC testnet. Deposits are not
                insured, yields are not fixed, and a protocol failure can cost
                you a large part of your deposit. Nothing here is financial
                advice.
              </p>
            </footer>
          </div>
        </Providers>
      </body>
    </html>
  );
}
