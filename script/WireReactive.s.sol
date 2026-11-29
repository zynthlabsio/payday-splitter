// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { PaydayReactive } from "../src/PaydayReactive.sol";

/// @notice Phase 2 step 4 — wire the SavingsSplitter into PaydayReactive (on Lasna).
///         Env: REACTIVE_ADDR, SPLITTER_ADDR.
contract WireReactive is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        PaydayReactive reactive = PaydayReactive(payable(vm.envAddress("REACTIVE_ADDR")));
        address splitter = vm.envAddress("SPLITTER_ADDR");

        vm.startBroadcast(pk);
        reactive.setSplitter(splitter);
        vm.stopBroadcast();

        console.log("PaydayReactive.splitter set to:", splitter);
    }
}
