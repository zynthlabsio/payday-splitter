// SPDX-License-Identifier: MIT

pragma solidity ^0.8.29;

import { AbstractReactive } from "@reactive/src/base/AbstractReactive.sol";
import { IReactive } from "@reactive/src/interfaces/IReactive.sol";
import { ISystemContract } from "@reactive/src/interfaces/ISystemContract.sol";

/// @title PaydayReactive
/// @notice Reactive contract (Reactive Lasna) that runs the Payday Splitter savings rule.
///
/// @dev Subscribes in its constructor to two events of the PaydayVault on the origin chain:
///        - `RuleUpdated` — mirrors each user's rule (threshold, split %, cooldown) locally,
///          since a reactive contract cannot read origin-chain storage; and
///        - `Deposited` — the trigger. For every deposit it applies the mirrored rule:
///          deposits at or below the threshold are ignored, deposits inside the user's
///          cooldown are ignored, and for the rest it computes the savings cut
///          (`splitBps` of the above-threshold excess) and requests a callback to the
///          SavingsSplitter on the destination chain via the Omni system contract.
///      All decisions happen on-chain in `react()` — no keeper, no off-chain bot.
contract PaydayReactive is AbstractReactive {
    /// @notice topic0 of `PaydayVault.Deposited(address,uint256,uint256)`.
    uint256 internal constant DEPOSITED_TOPIC = uint256(keccak256("Deposited(address,uint256,uint256)"));

    /// @notice topic0 of `PaydayVault.RuleUpdated(address,uint256,uint256,uint256)`.
    uint256 internal constant RULE_UPDATED_TOPIC =
        uint256(keccak256("RuleUpdated(address,uint256,uint256,uint256)"));

    /// @notice Gas limit granted to the destination-chain callback.
    uint64 internal constant CALLBACK_GAS_LIMIT = 1_000_000;

    /// @notice Mirror of the vault's per-user rule.
    struct Rule {
        uint256 threshold;
        uint256 splitBps;
        uint256 cooldownSeconds;
        bool active;
    }

    /// @notice Chain the PaydayVault lives on (Base Sepolia in production).
    uint256 public immutable originChainId;

    /// @notice The PaydayVault contract being watched.
    address public immutable vault;

    /// @notice Chain the SavingsSplitter lives on (same as origin for this build).
    uint256 public immutable destChainId;

    /// @notice Deployer / admin, allowed to wire the splitter once.
    address public immutable owner;

    /// @notice The SavingsSplitter that callbacks are requested to. Set after deployment
    ///         to break the reactive <-> callback deploy cycle.
    address public splitter;

    /// @notice Mirrored savings rule per user, synced from `RuleUpdated` events.
    mapping(address => Rule) public rules;

    /// @notice Origin-chain timestamp of each user's last executed split (cooldown base).
    mapping(address => uint256) public lastSplitAt;

    /// @notice How many log records `react()` has processed (observability).
    uint256 public reactCount;

    /// @notice How many of those were deposits.
    uint256 public depositsSeen;

    /// @notice How many savings callbacks have been requested.
    uint256 public splitsRequested;

    error NotOwner();
    error SplitterAlreadySet();
    error SplitterNotSet();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    /// @param originChainId_ Chain ID of the PaydayVault (84532 = Base Sepolia).
    /// @param vault_ Address of the PaydayVault on the origin chain.
    /// @param destChainId_ Chain ID of the SavingsSplitter (84532 = Base Sepolia).
    constructor(uint256 originChainId_, address vault_, uint256 destChainId_) payable {
        originChainId = originChainId_;
        vault = vault_;
        destChainId = destChainId_;
        owner = msg.sender;

        SYSTEM.subscribe(originChainId_, vault_, DEPOSITED_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE);
        SYSTEM.subscribe(
            originChainId_, vault_, RULE_UPDATED_TOPIC, REACTIVE_IGNORE, REACTIVE_IGNORE, REACTIVE_IGNORE
        );
    }

    /// @notice Wire the SavingsSplitter callback target. One-time, owner only.
    function setSplitter(address splitter_) external onlyOwner {
        if (splitter != address(0)) revert SplitterAlreadySet();
        splitter = splitter_;
    }

    /// @inheritdoc IReactive
    /// @dev Non-matching logs fall through silently — reverting as a filter would still be
    ///      billed by the system contract.
    function react(LogRecord calldata log_) external onlySystem {
        ++reactCount;

        if (log_.topic0 == RULE_UPDATED_TOPIC) {
            _onRuleUpdated(log_);
        } else if (log_.topic0 == DEPOSITED_TOPIC) {
            _onDeposited(log_);
        }
    }

    /// @dev Mirror a user's rule from a `RuleUpdated` event. topic1 is the indexed user;
    ///      the three rule parameters arrive ABI-encoded in the log data.
    function _onRuleUpdated(LogRecord calldata log_) internal {
        address user = address(uint160(log_.topic1));
        (uint256 threshold, uint256 splitBps, uint256 cooldownSeconds) =
            abi.decode(log_.data, (uint256, uint256, uint256));
        rules[user] = Rule(threshold, splitBps, cooldownSeconds, true);
    }

    /// @dev Apply the mirrored rule to a deposit and, when it clears the threshold and the
    ///      cooldown, request the savings callback. topic1 is the indexed user; `amount` and
    ///      the origin-chain `timestamp` arrive ABI-encoded in the log data. The cooldown is
    ///      evaluated against origin timestamps, not block numbers.
    function _onDeposited(LogRecord calldata log_) internal {
        ++depositsSeen;

        address user = address(uint160(log_.topic1));
        (uint256 amount, uint256 timestamp_) = abi.decode(log_.data, (uint256, uint256));

        Rule memory rule = rules[user];
        if (!rule.active || amount <= rule.threshold) return;

        uint256 last = lastSplitAt[user];
        if (last != 0 && timestamp_ < last + rule.cooldownSeconds) return;

        uint256 cut = ((amount - rule.threshold) * rule.splitBps) / 10_000;
        if (cut == 0) return;

        if (splitter == address(0)) revert SplitterNotSet();
        lastSplitAt[user] = timestamp_;
        ++splitsRequested;

        // The first payload argument is reserved: the network overwrites it with this
        // contract's address, which is how the splitter authenticates the callback.
        bytes memory payload = abi.encodeWithSignature("executeSplit(address,address,uint256)", address(0), user, cut);

        SYSTEM.requestCallbackV_1_0(
            ISystemContract.CallbackConfiguration_V_1_0({
                chainId: destChainId, recipient: splitter, gasLimit: CALLBACK_GAS_LIMIT, payload: payload
            })
        );
    }
}
