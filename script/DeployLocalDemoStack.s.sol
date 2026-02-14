// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {OracleRegistryReceiver} from "../src/OracleRegistryReceiver.sol";
import {MockCREForwarder} from "../src/MockCREForwarder.sol";
import {DemoLendingProtocol} from "../contracts/demo/DemoLendingProtocol.sol";
import {DemoMockV3Aggregator} from "../contracts/demo/DemoMockV3Aggregator.sol";

contract DeployLocalDemoStack is Script {
    // Default Anvil account #0 private key.
    uint256 internal constant ANVIL_DEFAULT_PRIVATE_KEY =
        0xac0974bec39a17e36ba4a6b4d238ff944bacb478cbed5efcae784d7bf4f2ff80;

    // Deterministic heartbeat fixtures for demo runs.
    uint256 internal constant STALE_AGE_SECONDS = 7200;
    uint256 internal constant HEALTHY_AGE_SECONDS = 300;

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
        address trustedCaller = vm.envOr("RECEIVER_TRUSTED_CALLER", address(0));
        bool allowlistReceiver = vm.envOr("ALLOWLIST_RECEIVER", true);

        address[] memory defaultReporters = new address[](1);
        defaultReporters[0] = vm.addr(deployerPrivateKey);
        address[] memory initialReporters = vm.envOr("INITIAL_REPORTERS", ",", defaultReporters);

        vm.startBroadcast(deployerPrivateKey);
        registry = new OracleRegistry(initialReporters);
        receiver = new OracleRegistryReceiver(address(registry), trustedCaller);
        forwarder = new MockCREForwarder();
        DemoMockV3Aggregator staleFeed = new DemoMockV3Aggregator(8, 2000e8, _resolveUpdatedAt(STALE_AGE_SECONDS));
        DemoMockV3Aggregator healthyFeed = new DemoMockV3Aggregator(8, 2100e8, _resolveUpdatedAt(HEALTHY_AGE_SECONDS));
        demoProtocol = new DemoLendingProtocol(address(staleFeed));

        if (allowlistReceiver) {
            registry.setReporter(address(receiver), true);
        }
        vm.stopBroadcast();

        _logAddress("DEMO_ORACLE_REGISTRY", address(registry));
        _logAddress("DEMO_ORACLE_REGISTRY_RECEIVER", address(receiver));
        _logAddress("DEMO_MOCK_CRE_FORWARDER", address(forwarder));
        _logAddress("DEMO_LENDING_PROTOCOL", address(demoProtocol));
        _logAddress("DEMO_STALE_HEARTBEAT_FEED", address(staleFeed));
        _logAddress("DEMO_HEALTHY_HEARTBEAT_FEED", address(healthyFeed));
        console2.log("DEMO_RECEIVER_ALLOWLISTED=", allowlistReceiver);
        _logAddress("DEMO_RECEIVER_TRUSTED_CALLER", trustedCaller);
    }

    function _logAddress(string memory key, address value) internal pure {
        console2.log(string.concat(key, "=", vm.toString(value)));
    }

    function _resolveUpdatedAt(uint256 ageSeconds) internal view returns (uint256) {
        return block.timestamp > ageSeconds ? block.timestamp - ageSeconds : 1;
    }
}
