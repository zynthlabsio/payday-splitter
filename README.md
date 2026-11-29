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
 Base Sepolia (84532)                Reactive Lasna (5318007)            Base Sepolia (84532)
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
4. **`SavingsSplitter`** (back on Base Sepolia) receives the callback through the chain's
   callback proxy. The network injects the reactive contract's address as the first payload
   argument; the splitter authenticates it (`onlyCallbackSender`) and instructs the vault to
   move the cut into the `SavingsVault`.

Worked example: rule = *save 20% of anything over 100 tUSD*. A 1,000 tUSD payday arrives →
the reactive contract computes 20% × (1,000 − 100) = **180 tUSD** → seconds later 180 tUSD sits
in the SavingsVault and 820 tUSD remains spendable. The user did nothing after depositing.

## Contracts

| Contract | Chain | Role |
|---|---|---|
| `TestUSD` | Base Sepolia | Mintable ERC-20 mock used as the salary token (testnet only). |
| `PaydayVault` | Base Sepolia | Holds deposits and per-user rules; emits `Deposited` / `RuleUpdated`; releases savings cuts only to the splitter. |
| `SavingsVault` | Base Sepolia | Passive destination that accumulates the savings cuts. |
| `PaydayReactive` | Reactive Lasna | `AbstractReactive` (reactive-lib-omni). Subscribes in its constructor, mirrors rules, applies threshold + cooldown, computes cuts, requests callbacks. |
| `SavingsSplitter` | Base Sepolia | `AbstractCallback`. Authenticates the injected reactive sender and executes the move via the vault. |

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

## Status

Phase 1 (this repository state): contracts complete, full loop proven locally — `forge test`:
**8 passed, 0 failed**. Testnet deployment (Lasna + Base Sepolia), full-loop transaction
hashes, and the demo video follow in phase 2; see `BUILD-LOG.md`.

## License

MIT — see `LICENSE`. Contracts `TestUSD`, `PaydayVault`, `SavingsVault`, `PaydayReactive`,
and `SavingsSplitter` are original work for this buildathon. Libraries under `lib/` are the
official Reactive Network packages (`reactive-lib-omni`, `reactive-lib`, `reactive-test-lib`,
`system-smart-contracts`) and `forge-std`, each under its own license.
