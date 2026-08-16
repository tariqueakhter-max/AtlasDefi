# AtlasDefi

Automated stablecoin yield on BNB Smart Chain for people who are new to DeFi, with the risk stated
plainly instead of hidden behind an APY badge.

Users deposit USDT/USDC into an ERC-4626 vault. The vault routes funds only into venues that have a
reviewed, whitelisted adapter (Venus supply, PancakeSwap stable LP), under hard on-chain caps. An AI
advisor explains the risk in plain language but never holds keys, never signs, and never decides
allocations — those come from a deterministic risk engine and from caps enforced in the contract.

> **Status: unaudited, BSC testnet only, single-owner admin.** Do not put real money in this yet.
> See [Before mainnet](#before-mainnet).

## What it does

- **ERC-4626 stablecoin vault** (`AtlasVault`) with virtual-share protection against the classic
  first-depositor inflation attack.
- **Whitelisted adapters only**: `VenusSupplyAdapter` (supply-only, never borrows, never posts
  collateral) and `PancakeV2LPAdapter` (stable-pair LP, optional MasterChef staking, immutable
  reward swap path, slippage capped at 3%).
- **Layered caps**: per-adapter allocation in bps, absolute per-adapter asset cap, global deposit
  cap, per-transaction deposit cap.
- **Guardian pause + emergency exit**: pausing blocks deposits but never withdrawals, and emergency
  exit can only push funds back to the vault — never to an arbitrary address.
- **Profit-only fee**: 10% of realized profit, charged at withdrawal, paid in the vault's stablecoin
  straight to the fee recipient. Zero fee if the position is flat or down, and never a fee on
  principal. This is implemented with a per-holder cost basis that follows transferred shares.
- **Deterministic risk engine** in the web app: venue risk scores, three profiles (Guard / Balance /
  Growth), target allocations, and expected/flat/stress/severe scenarios.
- **AI advisor** behind a provider interface (OpenAI-compatible, OpenRouter, Anthropic) that is
  grounded in those deterministic facts, with a rules-based fallback so the product works with no
  API key at all. Every answer is labelled `model` or `rules`.

## Layout

```
contracts/   Foundry project: vault, adapters, tests, deploy scripts
web/         Next.js App Router frontend + /api/advisor
```

## Contracts

```bash
cd contracts
forge install       # first time only
forge build
forge test          # 61 tests
forge fmt
```

### Deploying to BSC testnet

```bash
cd contracts
cp .env.example .env    # fill in RPC, PRIVATE_KEY, ADMIN_ADDRESS, FEE_RECIPIENT, VENUS_VTOKEN
source .env

forge script script/Deploy.s.sol \
  --rpc-url "$BSC_TESTNET_RPC" --broadcast --verify
```

`Deploy.s.sol` derives the vault asset from the Venus market's `underlying()` so the vault and the
market can never be mismatched. It deploys the vault, deploys the Venus adapter, grants the
strategist and guardian roles to `ADMIN_ADDRESS`, and whitelists the adapter.

To add the PancakeSwap venue afterwards, fill in the `PANCAKE_*` variables and run:

```bash
forge script script/AddPancakeAdapter.s.sol --rpc-url "$BSC_TESTNET_RPC" --broadcast
```

**Verify every protocol address against official Venus and PancakeSwap documentation before
broadcasting.** The values in `.env.example` are a starting point, not a source of truth.

## Web app

```bash
cd web
npm install
cp .env.example .env.local     # vault address + optional AI key
npm run sync-abi               # regenerate the ABI from contracts/out
npm run dev                    # http://localhost:3000
npm run lint && npm run typecheck && npm run build
```

With no vault address configured the app still runs: the risk quiz, profiles, allocation targets,
scenarios and advisor are all computed locally. Deposit/withdraw require a deployed vault.

### AI provider key

Set `AI_API_KEY` (plus `AI_PROVIDER`, and `AI_MODEL`/`AI_BASE_URL` if you are not using the
defaults) in `web/.env.local`. Without it `/api/advisor` answers from the deterministic risk engine
and reports `source: "rules"`. The key is only ever read server-side; it is never sent to the
browser, and `GET /api/advisor` exposes only whether a provider is configured.

## Fee model in detail

On deposit, the deposited amount is added to `costBasis[receiver]`. On exit of `shares`:

```
basis  = costBasis[holder] * shares / balanceOf(holder)
profit = max(grossAssets - basis, 0)
fee    = profit * profitFeeBps / 10_000      // 1_000 bps = 10%
net    = grossAssets - fee
```

`previewExit(holder, shares)` returns `(grossAssets, profit, fee, netAssets)`, which is exactly what
the UI shows before a withdrawal. `profitFeeBps` is admin-settable but hard-capped at
`MAX_PROFIT_FEE_BPS = 2_000` (20%) in the contract.

## Honest limitations

- Unaudited code. A bug in the vault or an adapter can lose funds.
- Venus or PancakeSwap being exploited, or a stablecoin depegging, loses funds regardless of how
  correct this code is.
- Yield is variable and can be near zero. Nothing here is a guarantee, and "risk-managed" is not
  "risk-free".
- The admin is currently a single EOA on testnet. That address can change caps, whitelist adapters
  and set the fee recipient.
- No AI model can make any of the above safe; the advisor's job is to explain it, not to remove it.

## Before mainnet

1. External audit of the vault and both adapters.
2. Admin behind a `TimelockController` owned by a Gnosis Safe multisig; guardian as a separate
   signer set so pausing stays fast.
3. Re-verified Venus market and PancakeSwap pair/farm addresses from official docs.
4. Conservative deposit caps for a staged ramp, plus monitoring and a written incident runbook.
5. Frontend deployed with a pinned RPC and its own alerting.
