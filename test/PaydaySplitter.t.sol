// SPDX-License-Identifier: MIT

pragma solidity ^0.8.29;

import { ReactiveTest, FeeMode, CallbackResult } from "reactive-test-lib/ReactiveTest.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { TestUSD } from "../src/TestUSD.sol";
import { PaydayVault } from "../src/PaydayVault.sol";
import { SavingsVault } from "../src/SavingsVault.sol";
import { PaydayReactive } from "../src/PaydayReactive.sol";
import { SavingsSplitter } from "../src/SavingsSplitter.sol";

/// @notice End-to-end tests for Payday Splitter on the Reactive Omni test harness
///         (reactive-test-lib, `omni` branch). The harness deploys the real Omni system
///         contract at 0x8888…8888 and per-chain callback proxies, records the origin
///         chain's logs, and replays them through the match → react() → callback pipeline:
///         the Omni-era equivalent of the legacy `triggerAndReact()` single-step flow.
///
///         Topology under test (testnet IDs, shared EVM):
///           PaydayVault (Base Sepolia 84532) --Deposited--> PaydayReactive (Lasna 5318007)
///             --requestCallbackV_1_0--> SavingsSplitter (Base Sepolia 84532) -> SavingsVault
contract PaydaySplitterTest is ReactiveTest {
    uint256 internal constant LASNA = 5318007;
    uint256 internal constant BASE_SEPOLIA = 84532;

    address internal user = address(0xA11CE);

    TestUSD internal token;
    PaydayVault internal vault;
    SavingsVault internal savings;
    PaydayReactive internal reactive;
    SavingsSplitter internal splitter;

    function setUp() public {
        _reactiveSetUp(LASNA);
        address callbackProxy = _registerChain(BASE_SEPOLIA);

        token = new TestUSD();
        savings = new SavingsVault(token);
        vault = new PaydayVault(token, savings);
        reactive = new PaydayReactive{ value: 1 ether }(BASE_SEPOLIA, address(vault), BASE_SEPOLIA);
        splitter = new SavingsSplitter(callbackProxy, address(reactive), vault);
        vault.setSplitter(address(splitter));
        reactive.setSplitter(address(splitter));

        _registerContract(LASNA, address(reactive));
        _registerContract(BASE_SEPOLIA, address(vault));
        _registerContract(BASE_SEPOLIA, address(splitter));
        _registerContract(BASE_SEPOLIA, address(savings));

        token.mint(user, 10_000 ether);
        vm.prank(user);
        token.approve(address(vault), type(uint256).max);
    }

    // ---------------------------------------------------------------------------
    // Helpers
    // ---------------------------------------------------------------------------

    function _setRule(uint256 threshold_, uint256 splitBps_, uint256 cooldown_) internal {
        vm.prank(user);
        vault.setRule(threshold_, splitBps_, cooldown_);
    }

    function _deposit(uint256 amount_) internal {
        vm.prank(user);
        vault.deposit(amount_);
    }

    /// @dev Run one origin-chain action batch, then one reactive cycle on Lasna.
    function _runCycle() internal returns (CallbackResult[] memory) {
        _switchToChain(LASNA);
        return _react(FeeMode.Subsidized);
    }

    // ---------------------------------------------------------------------------
    // The full loop
    // ---------------------------------------------------------------------------

    /// @notice Deposit above the threshold → reactive contract computes the cut →
    ///         callback moves it from the vault into the SavingsVault.
    ///         Rule: save 20% of anything over 100 tUSD. Deposit 1_000 → cut = 20% of 900 = 180.
    function test_fullLoop_movesSavingsCut() public {
        _switchToChain(BASE_SEPOLIA);
        _setRule(100 ether, 2_000, 0);
        _deposit(1_000 ether);

        CallbackResult[] memory results = _runCycle();

        assertEq(results.length, 1, "exactly one callback delivered");
        assertTrue(results[0].success, "callback succeeded");
        assertEq(results[0].destChainId, BASE_SEPOLIA);
        assertEq(results[0].recipient, address(splitter));
        assertEq(results[0].sender, address(reactive), "injected sender is the reactive contract");

        assertEq(savings.savedBalance(), 180 ether, "savings cut landed in the SavingsVault");
        assertEq(vault.balances(user), 820 ether, "remainder stays spendable in the vault");
        assertEq(splitter.splitsExecuted(), 1);
        assertEq(splitter.totalSaved(), 180 ether);
        assertEq(reactive.splitsRequested(), 1);
        assertEq(reactive.depositsSeen(), 1);
    }

    /// @notice A deposit at or below the threshold is seen by the reactive contract but
    ///         produces no callback and moves no funds.
    function test_belowThreshold_noCallback() public {
        _switchToChain(BASE_SEPOLIA);
        _setRule(100 ether, 2_000, 0);
        _deposit(50 ether);

        CallbackResult[] memory results = _runCycle();

        assertEq(results.length, 0, "no callback below threshold");
        assertEq(reactive.depositsSeen(), 1, "reactive contract did see the deposit");
        assertEq(reactive.splitsRequested(), 0);
        assertEq(savings.savedBalance(), 0);
        assertEq(vault.balances(user), 50 ether);
    }

    /// @notice Without a registered rule, deposits are ignored entirely.
    function test_depositWithoutRule_noCallback() public {
        _switchToChain(BASE_SEPOLIA);
        _deposit(1_000 ether);

        CallbackResult[] memory results = _runCycle();

        assertEq(results.length, 0, "no rule, no callback");
        assertEq(reactive.splitsRequested(), 0);
        assertEq(savings.savedBalance(), 0);
    }

    /// @notice The per-user cooldown is enforced on origin timestamps: a second deposit
    ///         inside the cooldown window does not split; one after it does.
    function test_cooldownRespected() public {
        vm.warp(1_000_000);
        _switchToChain(BASE_SEPOLIA);
        _setRule(100 ether, 2_000, 3_600);
        _deposit(1_000 ether);

        CallbackResult[] memory first = _runCycle();
        assertEq(first.length, 1, "first deposit splits");
        assertEq(savings.savedBalance(), 180 ether);

        // 10 minutes later: inside the 1-hour cooldown.
        vm.warp(1_000_600);
        _switchToChain(BASE_SEPOLIA);
        _deposit(1_000 ether);

        CallbackResult[] memory second = _runCycle();
        assertEq(second.length, 0, "deposit inside cooldown does not split");
        assertEq(savings.savedBalance(), 180 ether, "savings unchanged during cooldown");
        assertEq(reactive.depositsSeen(), 2, "both deposits were seen");

        // After the cooldown expires, splits resume.
        vm.warp(1_003_601);
        _switchToChain(BASE_SEPOLIA);
        _deposit(1_000 ether);

        CallbackResult[] memory third = _runCycle();
        assertEq(third.length, 1, "deposit after cooldown splits again");
        assertEq(savings.savedBalance(), 360 ether);
        assertEq(splitter.splitsExecuted(), 2);
    }

    /// @notice A rule update mid-stream is mirrored before the next deposit is judged:
    ///         raising the split to 50% applies to the deposit that follows it.
    function test_ruleUpdateAppliesToNextDeposit() public {
        _switchToChain(BASE_SEPOLIA);
        _setRule(100 ether, 2_000, 0);
        _setRule(100 ether, 5_000, 0);
        _deposit(1_000 ether);

        CallbackResult[] memory results = _runCycle();

        assertEq(results.length, 1);
        assertEq(savings.savedBalance(), 450 ether, "50% of the 900 excess");
    }

    // ---------------------------------------------------------------------------
    // Authentication
    // ---------------------------------------------------------------------------

    /// @notice Only the system contract may call react().
    function test_reactRejectsNonSystemCaller() public {
        IReactive.LogRecord memory log_;
        vm.expectRevert();
        reactive.react(log_);
    }

    /// @notice The splitter rejects callbacks whose injected sender is not PaydayReactive.
    function test_executeSplitRejectsWrongSender() public {
        vm.expectRevert();
        splitter.executeSplit(address(0xBEEF), user, 1 ether);
    }

    /// @notice The vault only moves savings for the splitter.
    function test_moveToSavingsRejectsNonSplitter() public {
        vm.expectRevert();
        vault.moveToSavings(user, 1 ether);
    }
}
