// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { PaydayReactive } from "../src/PaydayReactive.sol";

/// @notice Phase 2 step 2 — deploy PaydayReactive on Reactive Lasna, funded with lREACT
///         (the constructor balance pays for callback requests).
///         Env: VAULT_ADDR (PaydayVault on the origin chain),
///              ORIGIN_CHAIN_ID (11155111 = Ethereum Sepolia),
///              FUND_LREACT (constructor funding, wei).
contract DeployReactive is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address vault = vm.envAddress("VAULT_ADDR");
        uint256 originChainId = vm.envUint("ORIGIN_CHAIN_ID");
        uint256 fund = vm.envUint("FUND_LREACT");

        vm.startBroadcast(pk);
        PaydayReactive reactive = new PaydayReactive{ value: fund }(originChainId, vault, originChainId);
        vm.stopBroadcast();

        console.log("PaydayReactive:", address(reactive));
        console.log("Funded with (wei):", fund);
    }
}
