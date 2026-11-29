// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { SavingsSplitter } from "../src/SavingsSplitter.sol";
import { PaydayVault } from "../src/PaydayVault.sol";

/// @notice Phase 2 step 3 — deploy SavingsSplitter on the origin chain (Ethereum Sepolia)
///         and wire it into the PaydayVault.
///         Env: VAULT_ADDR, REACTIVE_ADDR (PaydayReactive on Lasna),
///              CALLBACK_PROXY (Ethereum Sepolia callback proxy).
contract DeploySplitter is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        PaydayVault vault = PaydayVault(vm.envAddress("VAULT_ADDR"));
        address reactive = vm.envAddress("REACTIVE_ADDR");
        address callbackProxy = vm.envAddress("CALLBACK_PROXY");

        vm.startBroadcast(pk);
        SavingsSplitter splitter = new SavingsSplitter(callbackProxy, reactive, vault);
        vault.setSplitter(address(splitter));
        vm.stopBroadcast();

        console.log("SavingsSplitter:", address(splitter));
    }
}
