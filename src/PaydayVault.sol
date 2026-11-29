// SPDX-License-Identifier: MIT

pragma solidity ^0.8.29;

import { TestUSD } from "./TestUSD.sol";
import { SavingsVault } from "./SavingsVault.sol";

/// @title PaydayVault
/// @notice Origin-chain contract (Base Sepolia) where a user's "salary" lands.
///
/// @dev A user deposits TestUSD here and registers a savings rule (threshold, split
///      percentage, cooldown). Both actions emit events that the PaydayReactive contract
///      on Reactive Lasna subscribes to:
///        - `RuleUpdated` mirrors the user's rule into the reactive contract, and
///        - `Deposited` triggers the reactive decision + callback.
///      The savings cut itself is executed back here by the SavingsSplitter via
///      `moveToSavings`, which only the splitter may call.
contract PaydayVault {
    /// @notice A user's savings rule.
    /// @param threshold Deposits at or below this amount are left untouched.
    /// @param splitBps Share of the above-threshold excess to save, in basis points.
    /// @param cooldownSeconds Minimum seconds between two splits for this user.
    /// @param active Whether the rule is in force.
    struct Rule {
        uint256 threshold;
        uint256 splitBps;
        uint256 cooldownSeconds;
        bool active;
    }

    /// @notice The salary token held by this vault.
    TestUSD public immutable token;

    /// @notice Where savings cuts are moved to.
    SavingsVault public immutable savingsVault;

    /// @notice Deployer / admin, allowed to wire the splitter once.
    address public immutable owner;

    /// @notice The SavingsSplitter contract — the only caller of `moveToSavings`.
    address public splitter;

    /// @notice Spendable (not-yet-saved) balance per user.
    mapping(address => uint256) public balances;

    /// @notice Savings rule per user.
    mapping(address => Rule) public rules;

    /// @notice Emitted on every deposit; this is the event the reactive contract reacts to.
    /// @dev `amount` and `timestamp` are non-indexed and arrive in the log record's data.
    event Deposited(address indexed user, uint256 amount, uint256 timestamp);

    /// @notice Emitted whenever a user sets or updates their rule; the reactive contract
    ///         mirrors the rule from this event.
    event RuleUpdated(address indexed user, uint256 threshold, uint256 splitBps, uint256 cooldownSeconds);

    /// @notice Emitted when a savings cut is moved into the SavingsVault.
    event SavingsMoved(address indexed user, uint256 amount);

    error NotOwner();
    error NotSplitter();
    error SplitterAlreadySet();
    error InsufficientBalance(uint256 available, uint256 required);
    error InvalidSplitBps(uint256 splitBps);

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    constructor(TestUSD token_, SavingsVault savingsVault_) {
        token = token_;
        savingsVault = savingsVault_;
        owner = msg.sender;
    }

    /// @notice Wire the SavingsSplitter. One-time, owner only — it breaks the deploy cycle
    ///         between the vault, the reactive contract, and the splitter.
    function setSplitter(address splitter_) external onlyOwner {
        if (splitter != address(0)) revert SplitterAlreadySet();
        splitter = splitter_;
    }

    /// @notice Set (or replace) the caller's savings rule.
    /// @param threshold_ Deposits at or below this amount are ignored.
    /// @param splitBps_ Share of the excess to save, in basis points (10_000 = 100%).
    /// @param cooldownSeconds_ Minimum seconds between two splits.
    function setRule(uint256 threshold_, uint256 splitBps_, uint256 cooldownSeconds_) external {
        if (splitBps_ > 10_000) revert InvalidSplitBps(splitBps_);
        rules[msg.sender] = Rule(threshold_, splitBps_, cooldownSeconds_, true);
        emit RuleUpdated(msg.sender, threshold_, splitBps_, cooldownSeconds_);
    }

    /// @notice Deposit salary tokens into the vault. Emits `Deposited`, which is what the
    ///         reactive contract on Lasna is subscribed to.
    /// @param amount_ Amount of TestUSD to deposit (pulled via transferFrom).
    function deposit(uint256 amount_) external {
        token.transferFrom(msg.sender, address(this), amount_);
        balances[msg.sender] += amount_;
        emit Deposited(msg.sender, amount_, block.timestamp);
    }

    /// @notice Move a savings cut for `user_` into the SavingsVault.
    /// @dev Only callable by the SavingsSplitter, i.e. only as the result of a Reactive
    ///      Network callback requested by PaydayReactive.
    /// @param user_ The user whose balance the cut comes from.
    /// @param amount_ The cut amount computed by the reactive contract.
    function moveToSavings(address user_, uint256 amount_) external {
        if (msg.sender != splitter) revert NotSplitter();
        uint256 available = balances[user_];
        if (available < amount_) revert InsufficientBalance(available, amount_);
        balances[user_] = available - amount_;
        token.transfer(address(savingsVault), amount_);
        emit SavingsMoved(user_, amount_);
    }
}
