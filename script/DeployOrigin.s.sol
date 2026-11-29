// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { TestUSD } from "../src/TestUSD.sol";
import { SavingsVault } from "../src/SavingsVault.sol";
import { PaydayVault } from "../src/PaydayVault.sol";

/// @notice Phase 2 step 1 — deploy the origin-chain contracts (Ethereum Sepolia):
///         TestUSD -> SavingsVault -> PaydayVault.
contract DeployOrigin is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        vm.startBroadcast(pk);

        TestUSD token = new TestUSD();
        SavingsVault savingsVault = new SavingsVault(token);
        PaydayVault vault = new PaydayVault(token, savingsVault);

        vm.stopBroadcast();

        console.log("TestUSD:", address(token));
        console.log("SavingsVault:", address(savingsVault));
        console.log("PaydayVault:", address(vault));
    }
}
