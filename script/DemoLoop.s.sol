// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import { Script, console } from "forge-std/Script.sol";
import { TestUSD } from "../src/TestUSD.sol";
import { PaydayVault } from "../src/PaydayVault.sol";

/// @notice Phase 2 step 5 — the live demo loop on the origin chain (Ethereum Sepolia).
///         Mints salary tokens to the deployer, registers the savings rule
///         (save 20% of anything above 100 tUSD, 1-hour cooldown), then makes three
///         deposits that exercise the three reactive paths:
///           1. 50 tUSD   — below threshold  -> no callback expected
///           2. 1000 tUSD — above threshold  -> callback, cut = 20% x 900 = 180 tUSD
///           3. 1000 tUSD — inside cooldown  -> no callback expected
///         Env: TOKEN_ADDR, VAULT_ADDR.
contract DemoLoop is Script {
    function run() external {
        uint256 pk = vm.envUint("PRIVATE_KEY");
        address me = vm.addr(pk);
        TestUSD token = TestUSD(vm.envAddress("TOKEN_ADDR"));
        PaydayVault vault = PaydayVault(vm.envAddress("VAULT_ADDR"));

        vm.startBroadcast(pk);

        token.mint(me, 10_000 ether);
        token.approve(address(vault), type(uint256).max);
        vault.setRule(100 ether, 2_000, 3_600);

        vault.deposit(50 ether); // below threshold
        vault.deposit(1_000 ether); // above threshold -> split expected
        vault.deposit(1_000 ether); // within cooldown -> no split

        vm.stopBroadcast();

        console.log("Demo loop deposits broadcast from:", me);
    }
}
