// SPDX-License-Identifier: MIT

pragma solidity ^0.8.29;

import { AbstractCallback } from "@reactive/src/base/AbstractCallback.sol";
import { IPayable } from "@reactive/src/interfaces/IPayable.sol";
import { PaydayVault } from "./PaydayVault.sol";

/// @title SavingsSplitter
/// @notice Destination-chain callback contract (Base Sepolia) for Payday Splitter.
///
/// @dev Receives the callbacks requested by PaydayReactive on Lasna, delivered through the
///      chain's callback proxy. The first payload argument is injected by the network with
///      the requesting reactive contract's address and is authenticated with
///      `onlyCallbackSender`; on success the splitter instructs the PaydayVault to move the
///      computed savings cut into the SavingsVault and records the split.
contract SavingsSplitter is AbstractCallback {
    /// @notice The vault this splitter moves funds out of.
    PaydayVault public immutable vault;

    /// @notice How many splits have been executed.
    uint256 public splitsExecuted;

    /// @notice Total amount saved across all splits.
    uint256 public totalSaved;

    /// @notice Emitted for every executed split.
    event SplitExecuted(address indexed user, uint256 amount);

    /// @param callbackProxy_ The destination chain's callback proxy (the authorized caller).
    /// @param reactive_ The PaydayReactive contract — the only accepted callback sender.
    /// @param vault_ The PaydayVault on this chain.
    constructor(address callbackProxy_, address reactive_, PaydayVault vault_)
        AbstractCallback(IPayable(payable(callbackProxy_)), reactive_)
    {
        vault = vault_;
    }

    /// @notice Execute one savings split. Called by the callback proxy with `sender_` set to
    ///         the requesting reactive contract's address.
    /// @param sender_ Injected by the network; must equal the PaydayReactive address.
    /// @param user_ The user whose deposit triggered the split.
    /// @param amount_ The savings cut computed by the reactive contract.
    function executeSplit(address sender_, address user_, uint256 amount_) external onlyCallbackSender(sender_) {
        vault.moveToSavings(user_, amount_);
        ++splitsExecuted;
        totalSaved += amount_;
        emit SplitExecuted(user_, amount_);
    }
}
