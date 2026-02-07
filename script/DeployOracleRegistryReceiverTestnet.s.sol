// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {OracleRegistryReceiver} from "../src/OracleRegistryReceiver.sol";

contract DeployOracleRegistryReceiverTestnet is Script {
    function run() external returns (OracleRegistryReceiver receiver) {
        uint256 deployerPrivateKey = vm.envUint("TESTNET_PRIVATE_KEY");
        address registryAddress = vm.envAddress("ORACLE_REGISTRY_ADDRESS");
        address trustedCaller = vm.envOr("RECEIVER_TRUSTED_CALLER", address(0));
        bool allowlistReceiver = vm.envOr("ALLOWLIST_RECEIVER", true);

        vm.startBroadcast(deployerPrivateKey);
        receiver = new OracleRegistryReceiver(registryAddress, trustedCaller);

        if (allowlistReceiver) {
            OracleRegistry(registryAddress).setReporter(address(receiver), true);
        }
        vm.stopBroadcast();

        console2.log("OracleRegistryReceiver deployed to", address(receiver));
        console2.log("Registry", registryAddress);
        console2.log("Trusted caller", trustedCaller);
        console2.log("Allowlisted as reporter", allowlistReceiver);
    }
}
