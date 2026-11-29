// SPDX-License-Identifier: MIT

pragma solidity ^0.8.29;

import { TestUSD } from "./TestUSD.sol";

/// @title SavingsVault
/// @notice Passive destination account for Payday Splitter savings cuts.
/// @dev Holds TestUSD moved out of the PaydayVault by the SavingsSplitter. Deliberately
///      minimal: the point of the demo is that funds arrive here with no user action.
contract SavingsVault {
    /// @notice The token this vault accumulates.
    TestUSD public immutable token;

    constructor(TestUSD token_) {
        token = token_;
    }

    /// @notice Total savings accumulated in this vault.
    function savedBalance() external view returns (uint256) {
        return token.balanceOf(address(this));
    }
}
