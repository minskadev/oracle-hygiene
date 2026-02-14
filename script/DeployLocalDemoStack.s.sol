// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {OracleRegistryReceiver} from "../src/OracleRegistryReceiver.sol";
import {MockCREForwarder} from "../src/MockCREForwarder.sol";
import {DemoLendingProtocol} from "../contracts/demo/DemoLendingProtocol.sol";

contract DeployLocalDemoStack is Script {
    // Default Anvil account #0 private key.
    uint256 internal constant ANVIL_DEFAULT_PRIVATE_KEY =
        0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    // Fixed demo feed used across deploy + feed fixture.
    address internal constant DEMO_FEED = 0x3333333333333333333333333333333333333333;

    function run()
        external
        returns (
            OracleRegistry registry,
            OracleRegistryReceiver receiver,
            MockCREForwarder forwarder,
            DemoLendingProtocol demoProtocol
        )
    {
        uint256 deployerPrivateKey = vm.envOr("LOCAL_PRIVATE_KEY", ANVIL_DEFAULT_PRIVATE_KEY);
        address deployer = vm.addr(deployerPrivateKey);
        address trustedCaller = vm.envOr("RECEIVER_TRUSTED_CALLER", address(0));
        bool allowlistReceiver = vm.envOr("ALLOWLIST_RECEIVER", true);

        address[] memory defaultReporters = new address[](1);
        defaultReporters[0] = deployer;
        address[] memory initialReporters = vm.envOr("INITIAL_REPORTERS", ",", defaultReporters);

        vm.startBroadcast(deployerPrivateKey);
        registry = new OracleRegistry(initialReporters);
        receiver = new OracleRegistryReceiver(address(registry), trustedCaller);
        forwarder = new MockCREForwarder();
        demoProtocol = new DemoLendingProtocol(DEMO_FEED);

        if (allowlistReceiver) {
            registry.setReporter(address(receiver), true);
        }
        vm.stopBroadcast();

        _logAddress("DEMO_ORACLE_REGISTRY", address(registry));
        _logAddress("DEMO_ORACLE_REGISTRY_RECEIVER", address(receiver));
        _logAddress("DEMO_MOCK_CRE_FORWARDER", address(forwarder));
        _logAddress("DEMO_LENDING_PROTOCOL", address(demoProtocol));
        _logAddress("DEMO_DEPRECATED_FEED_ADDRESS", DEMO_FEED);
        console2.log("DEMO_RECEIVER_ALLOWLISTED=", allowlistReceiver);
        _logAddress("DEMO_RECEIVER_TRUSTED_CALLER", trustedCaller);
    }

    function _logAddress(string memory key, address value) internal pure {
        console2.log(string.concat(key, "=", vm.toString(value)));
    }
}
