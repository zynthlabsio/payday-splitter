# Payday Splitter

**Every time money lands, your savings cut moves itself.**

Payday Splitter is a set-and-forget savings rule built on [Reactive Network](https://reactive.network)
(Omni). A user deposits their "salary" into a vault and registers a simple rule — *save X% of
anything above a threshold, at most once per cooldown*. From that moment the rule executes
itself: no keeper, no off-chain bot, no reminder, no bank standing order. The automation lives
entirely on-chain, in a reactive contract.

Built for the **Reactive Omni Buildathon** (DoraHacks), track **Set It and Forget It**.

## How it works

```
 Ethereum Sepolia (11155111)         Reactive Lasna (5318007)         Ethereum Sepolia (11155111)
 ┌──────────────────┐   Deposited   ┌────────────────────┐   callback   ┌──────────────────┐
 │   PaydayVault    │ ─────────────▶│   PaydayReactive   │ ───────────▶ │ SavingsSplitter  │
 │                  │  RuleUpdated  │                    │  via system  │                  │
 │  holds deposits, │ ─────────────▶│  mirrors the rule, │  contract    │  authenticates   │
 │  stores the rule │               │  applies threshold │              │  the reactive    │
 └──────────────────┘               │  + cooldown,       │              │  sender, then    │
          ▲                         │  computes the cut  │              │  moves the cut   │
          │ deposit                 └────────────────────┘              └────────┬─────────┘
          │                                                                      │
     user salary                                                                 ▼
                                                                      ┌──────────────────┐
                                                                      │  SavingsVault    │
                                                                      └──────────────────┘
```

1. **The user sets a rule** on `PaydayVault` (`setRule`): a threshold, a split percentage
   (basis points), and a cooldown. The vault emits `RuleUpdated`.
2. **The user deposits** TestUSD into `PaydayVault` (`deposit`). The vault emits
   `Deposited(user, amount, timestamp)`.
3. **`PaydayReactive`** (on Reactive Lasna) is subscribed to both events. It mirrors each
   user's rule from `RuleUpdated` events — a reactive contract cannot read origin-chain
   storage, so the rule travels with the events. On `Deposited` it does the real work:
   - deposit at or below the threshold → nothing happens;
   - deposit inside the user's cooldown (compared on origin timestamps, not block numbers) → nothing happens;
   - otherwise it computes the savings cut — the split percentage of the *above-threshold
     excess* — and requests a callback via the Omni system contract
     (`SYSTEM.requestCallbackV_1_0`, system contract `0x8888888888888888888888888888888888888888`).
4. **`SavingsSplitter`** (back on Ethereum Sepolia) receives the callback through the chain's
   callback proxy. The network injects the reactive contract's address as the first payload
   argument; the splitter authenticates it (`onlyCallbackSender`) and instructs the vault to
   move the cut into the `SavingsVault`.

Worked example: rule = *save 20% of anything over 100 tUSD*. A 1,000 tUSD payday arrives →
the reactive contract computes 20% × (1,000 − 100) = **180 tUSD** → seconds later 180 tUSD sits
in the SavingsVault and 820 tUSD remains spendable. The user did nothing after depositing.

## Contracts

| Contract | Chain | Role |
|---|---|---|
| `TestUSD` | Ethereum Sepolia | Mintable ERC-20 mock used as the salary token (testnet only). |
| `PaydayVault` | Ethereum Sepolia | Holds deposits and per-user rules; emits `Deposited` / `RuleUpdated`; releases savings cuts only to the splitter. |
| `SavingsVault` | Ethereum Sepolia | Passive destination that accumulates the savings cuts. |
| `PaydayReactive` | Reactive Lasna | `AbstractReactive` (reactive-lib-omni). Subscribes in its constructor, mirrors rules, applies threshold + cooldown, computes cuts, requests callbacks. |
| `SavingsSplitter` | Ethereum Sepolia | `AbstractCallback`. Authenticates the injected reactive sender and executes the move via the vault. |

The reactive ↔ callback deploy cycle (each side needs the other's address) is broken the
standard way: the splitter is wired into both contracts with one-time owner setters
(`setSplitter`) after deployment.

## Build & test

Requires [Foundry](https://getfoundry.sh). Dependencies are git submodules — clone with
`--recursive` or run `git submodule update --init`.

```bash
forge build
forge test
```

The test suite (`test/PaydaySplitter.t.sol`, 8 tests) runs on the official
**reactive-test-lib** (`omni` branch), which deploys the real Omni system contract and
per-chain callback proxies inside a single Foundry EVM and replays the recorded origin logs
through the faithful match → `react()` → callback pipeline. It covers:

- the full loop: deposit → reaction → callback → funds in the SavingsVault (exact amounts);
- deposits below the threshold and deposits without a rule (no callback);
- the per-user cooldown across multiple reactive cycles (timestamps, not blocks);
- rule updates being mirrored and applied to the next deposit;
- authentication: `react()` rejects non-system callers, the splitter rejects callbacks from
  any sender other than the reactive contract, and the vault only moves savings for the
  splitter.

## Live deployment (testnet, 29 Nov 2026)

The system is deployed and the full loop has executed live. The origin/destination chain is
**Ethereum Sepolia** (the contracts are chain-agnostic; Ethereum Sepolia was used because
that is where the deployer's testnet funds were).

| Contract | Chain | Address |
|---|---|---|
| `TestUSD` | Ethereum Sepolia | `0x4A0530773C6eCa1Cc74b04a90180BaE1C11Fa6Da` |
| `SavingsVault` | Ethereum Sepolia | `0xC830e6c0e97EFB603327c18655a9468197D4030F` |
| `PaydayVault` | Ethereum Sepolia | `0xd92c0995a26c78AF9d6a4099A17F41735249F1Bd` |
| `SavingsSplitter` | Ethereum Sepolia | `0xAfd91dE2f3fB8c428572A179b8c99f70E486f718` |
| `PaydayReactive` | Reactive Lasna | `0x126AF9585953004cbB9c5a0B37FC5616DD5F3B43` |

Callback proxy used on Ethereum Sepolia: `0xAa14d9Cd0f788Ca23d11805986C1d8bd035D23b4`.
`PaydayReactive` was funded with 4.5 lREACT at deployment (obtained by sending 0.05 Sepolia
ETH to the official Reactive faucet contract `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434`,
which credited 5.25 lREACT).

### The live loop, transaction by transaction

Rule registered: *save 20% of anything above 100 tUSD, 1-hour cooldown*
(`setRule` tx `0x7ce85ac00d4541b3b798ee2cef5b1b3a6e786d880bc3cacdecc09dc7b4ab0a7f`).

| # | Deposit (Ethereum Sepolia) | Reactive reaction (Lasna) | Callback (Ethereum Sepolia) |
|---|---|---|---|
| 1 | 50 tUSD — `0x98c026f3520c811cca0d0410fde9657083be3694489fb74807aa4df87524cf24` | Seen and ignored (below threshold) — `0xd406a4b9af2d5f100d8e5aa6b2ce6319ed301853bfb7a1dc7695330f396de99e` | — |
| 2 | 1,000 tUSD — `0xd301c7c1122d772b9ea67fd3d65e97bb76e18881e2014596013a7f0fb44d2f4b` | Cut computed (180 tUSD), callback requested — `0x9b8c5f72f91011f13215ced1b928368c9f2986bf03064d3b0df1b6e5734c9b40` | **Executed** — `0x1379f00b4256ea2bce0c5b99d62d825ad70a92f7de7478690d41aedab3f4a87f` |
| 3 | 1,000 tUSD — `0xb79c121d46035d145df9720eda1c81b2f09656c4ccf48daba524594660ea23cc` | Seen and ignored (inside cooldown) — `0xc11c7bfb53b5a04dbd4cb3945457444dd40a8a3968e974a155445e17e9b0fa00` | — |

Result, verified on-chain: exactly one callback was requested and executed; **180 tUSD** —
precisely 20% of the 900 tUSD excess — moved from the `PaydayVault` into the `SavingsVault`
with no user action after the deposits. The deposit block and the callback block are ~12
seconds apart on Ethereum Sepolia. On Lasna, `PaydayReactive` counters read
`reactCount = 4`, `depositsSeen = 3`, `splitsRequested = 1`; the callback cost ≈ 0.0687
lREACT, paid from the reactive contract's own balance.

Deployment transactions: TestUSD `0x8e3fbf250708a1f89e52d3001285d430f655397ae0a5459d64b93060e6d557b0`,
SavingsVault `0x21a63fe4e6f276dc3b9e915361c03b48be5c9aef4ee350a33e6333971405fe57`,
PaydayVault `0x64fb5cad542df0d2245439e48a4c6bc336ad1c69d51163fafef8c3a4247aa8d7`,
PaydayReactive `0x0492c7a8b221f13bd083366e4b56533635704f5852aa5ebbf3dd0f776505257f`,
SavingsSplitter `0xdd8182372665c7aea57ccf2daf9de60e6fbcbc7ecfbc22e7a6f189655bd4b66f`,
wiring: vault `setSplitter` `0xdc310d234052227388099dc67e91d6efa630b31c629576f3a0a67ff2e4a79625`,
reactive `setSplitter` `0xef2f6fd0580375e678c4346b7f6140cc6f05beb04d6d6d6ddf291ac5f565a1b6`.

Deploy scripts live in `script/` (Foundry): `DeployOrigin`, `DeployReactive`,
`DeploySplitter`, `WireReactive`, and `DemoLoop` (the three-deposit run above).

## Status

Phase 1: contracts complete, full loop proven locally — `forge test`: **8 passed, 0 failed**.
Phase 2: **deployed and executed live on testnet** (see above). Remaining: the demo video
and the DoraHacks submission; see `BUILD-LOG.md`.

## License

MIT — see `LICENSE`. Contracts `TestUSD`, `PaydayVault`, `SavingsVault`, `PaydayReactive`,
and `SavingsSplitter` are original work for this buildathon. Libraries under `lib/` are the
official Reactive Network packages (`reactive-lib-omni`, `reactive-lib`, `reactive-test-lib`,
`system-smart-contracts`) and `forge-std`, each under its own license.
