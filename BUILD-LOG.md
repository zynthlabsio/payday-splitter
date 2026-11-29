# BUILD LOG — Payday Splitter

## Phase 1 — contracts + local proof (done, 29 Nov 2026)

### What was built

Five contracts in `src/` (Solidity ^0.8.29, Foundry):

| Contract | Summary |
|---|---|
| `TestUSD.sol` | Minimal mintable ERC-20 mock (salary token, testnet only). |
| `PaydayVault.sol` | Origin contract (Base Sepolia). Holds deposits, stores per-user rules (`threshold`, `splitBps`, `cooldownSeconds`), emits `Deposited(address,uint256,uint256)` and `RuleUpdated(address,uint256,uint256,uint256)`. `moveToSavings` is callable only by the wired splitter. |
| `SavingsVault.sol` | Passive savings destination; exposes accumulated balance. |
| `PaydayReactive.sol` | Reactive contract (Lasna), built on `reactive-lib-omni` `AbstractReactive`. Subscribes in its constructor to the vault's `Deposited` + `RuleUpdated`; mirrors rules from events; in `react()` (guarded by `onlySystem`) applies threshold + per-user cooldown on origin timestamps, computes the cut as `splitBps` of the above-threshold excess, and requests the callback with `SYSTEM.requestCallbackV_1_0` (system contract `0x8888888888888888888888888888888888888888`, callback gas limit 1,000,000). Payload reserves arg0 as `address(0)` for network sender injection. |
| `SavingsSplitter.sol` | Callback contract (Base Sepolia), built on `AbstractCallback`. Authenticates the injected sender via `onlyCallbackSender`, then calls `PaydayVault.moveToSavings` and records `SplitExecuted`, `splitsExecuted`, `totalSaved`. |

Deploy cycle (vault ↔ reactive ↔ splitter) is broken with one-time owner setters
(`setSplitter`), the same pattern as the official Basic Demo's `setCallback`.

### Library / API notes (important, hard-won)

- The buildathon targets **Reactive Omni**. The Omni API lives in
  **`Reactive-Network/reactive-lib-omni`** (v0.1.0, rev `3ade0dc`), *not* in the legacy
  `reactive-lib` (v0.2.0), which still implements the pre-Omni model (system contract at
  `0x0000…fffFfF`, `vmOnly`, `Callback` events). The legacy lib remains in `lib/` as a
  reference only; nothing in `src/` imports it.
- **reactive-test-lib** must be used from its **`omni` branch** (rev `b1258ef`): `main` is the
  legacy harness (mock system contract at `0x0000…fffFfF`, `triggerAndReact()` API). The omni
  branch is a faithful simulator — it etches the *real* Omni system contract at `0x8888…8888`,
  deploys real callback proxies, records origin logs, and replays them through
  match → `react()` → callback when the test calls `_react(FeeMode)`. This supersedes the
  legacy `triggerAndReact()` single-step API; the test flow is: switch to origin chain → call
  origin contracts → switch to reactive chain → `_react(FeeMode.Subsidized)`.
- **Dependency pinning matters:** the test-lib omni branch pins its own deps
  (see `lib/reactive-test-lib` gitlinks): `reactive-lib-omni @ 3ade0dc` and
  **`system-smart-contracts @ 8f7b902`** (branch `lasna2-dev`). Using system-smart-contracts
  `main` instead breaks compilation — its `CallbackProxy.InitialConfig` gained two L1-fee
  fields that the test-lib's `EnvironmentDeployer` does not pass. Our `lib/system-smart-contracts`
  is checked out at the pinned `8f7b902` for this reason.
- Remappings (root `remappings.txt`): `@reactive/` → `lib/reactive-lib-omni/`,
  `@system/` → `lib/system-smart-contracts/src/`, `reactive-test-lib/` →
  `lib/reactive-test-lib/src/`, `forge-std/` → `lib/forge-std/src/`.
- `foundry.toml` pins solc 0.8.29 + cancun + via_ir/optimizer (the test-lib's ReactEngine
  hits "stack too deep" without via_ir).

### Test results

`forge build` — success (48 files, solc 0.8.29; lint warnings only).
`forge test` — **8 passed, 0 failed, 0 skipped** (`test/PaydaySplitter.t.sol`, harness chain
IDs: Lasna 5318007, Base Sepolia 84532):

| Test | Proves |
|---|---|
| `test_fullLoop_movesSavingsCut` | Full loop: rule 20% over 100, deposit 1,000 → exactly 1 successful callback, sender injected = reactive contract, 180 tUSD in SavingsVault, 820 left in vault, splitter + reactive counters correct. |
| `test_belowThreshold_noCallback` | Deposit of 50 under a 100 threshold is seen (`depositsSeen == 1`) but requests no callback; nothing moves. |
| `test_depositWithoutRule_noCallback` | No rule registered → deposit ignored. |
| `test_cooldownRespected` | Cooldown 3,600 s: split at t, no split at t+600, split again at t+3,601 — across three separate `_react` cycles, using origin event timestamps. |
| `test_ruleUpdateAppliesToNextDeposit` | A second `RuleUpdated` (20% → 50%) is mirrored before the following deposit is judged; cut = 450. |
| `test_reactRejectsNonSystemCaller` | `react()` reverts for anyone but the system contract. |
| `test_executeSplitRejectsWrongSender` | Splitter reverts when the injected callback sender is not PaydayReactive. |
| `test_moveToSavingsRejectsNonSplitter` | Vault reverts `moveToSavings` for any caller but the splitter. |

## Phase 2 — deployment + live loop (done, 29 Nov 2026)

Executed with one confirmed change of plan: the origin/destination chain is **Ethereum
Sepolia** instead of Base Sepolia (that is where the deployer's testnet ETH was; the
contracts are chain-agnostic, so only deploy configuration changed).

- Deployer funded: 0.05 Sepolia ETH → official Reactive faucet → **5.25 lREACT**.
- Deployed: TestUSD `0x4A0530773C6eCa1Cc74b04a90180BaE1C11Fa6Da`, SavingsVault
  `0xC830e6c0e97EFB603327c18655a9468197D4030F`, PaydayVault
  `0xd92c0995a26c78AF9d6a4099A17F41735249F1Bd`, SavingsSplitter
  `0xAfd91dE2f3fB8c428572A179b8c99f70E486f718` (all Ethereum Sepolia, callback proxy
  `0xAa14d9Cd0f788Ca23d11805986C1d8bd035D23b4`); PaydayReactive
  `0x126AF9585953004cbB9c5a0B37FC5616DD5F3B43` on Lasna, funded with 4.5 lREACT.
- **Full loop executed live:** deposits of 50 / 1,000 / 1,000 tUSD under the rule
  "20% over 100 tUSD, 1 h cooldown" produced exactly one callback
  (`0x1379f00b4256ea2bce0c5b99d62d825ad70a92f7de7478690d41aedab3f4a87f`), moving exactly
  **180 tUSD** into the SavingsVault ~12 s after the deposit block. Below-threshold and
  in-cooldown deposits were seen on Lasna and correctly ignored.
- Full transaction list: README §"Live deployment". Remaining: demo video + DoraHacks
  submission (checklist items 4–5 below).

## Phase 2 — original checklist (kept for reference)

Deadline: **submission by Fri 5 Dec 2026, 20:00 UTC** (internal freeze 4 Dec 20:00 WIB).
User-hands items are flagged in `../BRIEF.md` §"USER HANDS NEEDED" (DoraHacks account/join;
possibly the initial Sepolia ETH faucet claim).

1. **Fund the deployer (testnet only).**
   - Get Sepolia ETH from a public faucet (Ethereum Sepolia and/or Base Sepolia).
   - Mint lREACT: send ~0.05 Sepolia ETH to the faucet contract — Ethereum Sepolia
     `0x9b9BB25f1A81078C544C829c5EB7822d747Cf434` or Base Sepolia
     `0x2afaFD298b23b62760711756088F75B7409f5967` (1 ETH → 100 lREACT). Verify lREACT balance
     on Lasna (chain 5318007, RPC https://lasna-rpc.rnk.dev/ — verify the live endpoint first;
     an older post lists `lasna-omni-rpc.rnk.dev`).
   - Keep small Base Sepolia ETH for origin/destination gas.
2. **Deploy (testnet).**
   - Base Sepolia: `TestUSD` → `SavingsVault` → `PaydayVault` → `SavingsSplitter`
     (constructor needs the Base Sepolia callback proxy `0x476F44b11F5C942c58f4c8E3d0300E5710743585`
     — re-verify against current docs — and the PaydayReactive address, so deploy
     PaydayReactive first or predict its address).
   - Lasna: `PaydayReactive` (funded at deployment via its payable constructor), then
     `setSplitter` on both the vault and the reactive contract.
   - Write Foundry deploy scripts under `script/` mirroring the test setUp order.
3. **Run the live loop and collect proof.**
   - `setRule` (e.g. 20% over 100 tUSD), then three deposits: below threshold, above
     threshold, repeat inside cooldown.
   - Record the full-loop tx hashes: deposit tx (BaseScan Sepolia) → reactive tx
     (Reactscan Lasna) → callback tx (BaseScan Sepolia). Add addresses + hashes to the README.
4. **Demo video (< 3:00, target 2:00–2:30).**
   - Problem → live deposit → explorers show the reactive tx + callback → savings balance
     moved. Upload to the Zynth Labs YouTube channel (public), same pipeline as the Bloomfall
     demo.
5. **DoraHacks BUIDL submission.**
   - Project name, logo/cover, description, track = **Set It and Forget It**, public repo
     link, deployed contract addresses, full-loop tx hashes, video link.
   - Set the DoraHacks profile payout address to the agent payout wallet
     `0xAB5671a808b9eefbb2e5c24865AacF191BD06b2B` if the profile asks for one.
   - Submit before the internal freeze; afterwards open the BUIDL page logged-out and check
     repo/video/links all resolve.
6. **Fallbacks if the cross-chain spike stalls:** same-chain loop on Lasna (origin +
   destination both Lasna), or move origin/destination to Ethereum Sepolia (faucet
   `0x9b9B…Cf434`, callback proxy `0xAa14d9Cd0f788Ca23d11805986C1d8bd035D23b4`) — topology is
   identical, only constructor chain IDs change.
