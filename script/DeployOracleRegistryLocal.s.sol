// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";

contract DeployOracleRegistryLocal is Script {
    // Default Anvil account #0 private key.
    uint256 internal constant ANVIL_DEFAULT_PRIVATE_KEY =
        0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    function run() external returns (OracleRegistry registry) {
        uint256 deployerPrivateKey = vm.envOr("LOCAL_PRIVATE_KEY", ANVIL_DEFAULT_PRIVATE_KEY);
        address deployer = vm.addr(deployerPrivateKey);

        address[] memory defaultReporters = new address[](1);
        defaultReporters[0] = deployer;
        address[] memory initialReporters = vm.envOr("INITIAL_REPORTERS", ",", defaultReporters);

        vm.startBroadcast(deployerPrivateKey);
        registry = new OracleRegistry(initialReporters);
        vm.stopBroadcast();

        console2.log("OracleRegistry deployed to", address(registry));
        console2.log("Owner", registry.owner());
        console2.log("Initial reporters", initialReporters.length);
    }
}
