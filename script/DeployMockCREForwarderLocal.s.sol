// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {MockCREForwarder} from "../src/MockCREForwarder.sol";

contract DeployMockCREForwarderLocal is Script {
    // Default Anvil account #0 private key.
    uint256 internal constant ANVIL_DEFAULT_PRIVATE_KEY =
        0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    function run() external returns (MockCREForwarder forwarder) {
        uint256 deployerPrivateKey = vm.envOr("LOCAL_PRIVATE_KEY", ANVIL_DEFAULT_PRIVATE_KEY);

        vm.startBroadcast(deployerPrivateKey);
        forwarder = new MockCREForwarder();
        vm.stopBroadcast();

        console2.log("MockCREForwarder deployed to", address(forwarder));
    }
}
