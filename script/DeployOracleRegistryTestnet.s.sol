// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";

contract DeployOracleRegistryTestnet is Script {
    function run() external returns (OracleRegistry registry) {
        uint256 deployerPrivateKey = vm.envUint("TESTNET_PRIVATE_KEY");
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
