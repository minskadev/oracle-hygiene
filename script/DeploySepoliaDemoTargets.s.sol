// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {DemoLendingProtocol} from "../contracts/demo/DemoLendingProtocol.sol";
import {DemoMockV3Aggregator} from "../contracts/demo/DemoMockV3Aggregator.sol";
import {DemoMultiFeedProtocol} from "../contracts/demo/DemoMultiFeedProtocol.sol";

contract DeploySepoliaDemoTargets is Script {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;
    uint8 internal constant DEFAULT_DECIMALS = 8;
    int256 internal constant DEFAULT_STALE_ANSWER = 2000e8;
    int256 internal constant DEFAULT_HEALTHY_ANSWER = 2100e8;
    uint256 internal constant DEFAULT_HEARTBEAT_SECONDS = 3600;
    uint256 internal constant DEFAULT_STALE_AGE_SECONDS = 7200;
    uint256 internal constant DEFAULT_HEALTHY_AGE_SECONDS = 300;
    address internal constant DEFAULT_DEPRECATED_OVERRIDE_FEED = 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43;

    error UnsupportedChain(uint256 chainId);
    error ZeroAddress();
    error InvalidHeartbeatConfig();
    error InvalidMixedFeedConfig();

    function run()
        external
        returns (DemoLendingProtocol compliantProtocol, DemoLendingProtocol nonCompliantProtocol, DemoMultiFeedProtocol mixedProtocol)
    {
        if (block.chainid != SEPOLIA_CHAIN_ID) revert UnsupportedChain(block.chainid);

        uint256 deployerPrivateKey = vm.envUint("TESTNET_PRIVATE_KEY");
        bool deployFeeds = vm.envOr("SEPOLIA_DEPLOY_FEEDS", true);
        uint256 heartbeatSeconds = vm.envOr("SEPOLIA_DEMO_HEARTBEAT_SECONDS", DEFAULT_HEARTBEAT_SECONDS);
        uint256 staleAgeSeconds = vm.envOr("SEPOLIA_DEMO_STALE_AGE_SECONDS", DEFAULT_STALE_AGE_SECONDS);
        uint256 healthyAgeSeconds = vm.envOr("SEPOLIA_DEMO_HEALTHY_AGE_SECONDS", DEFAULT_HEALTHY_AGE_SECONDS);
        address deprecatedOverrideFeed = vm.envOr("SEPOLIA_DEPRECATED_OVERRIDE_FEED", DEFAULT_DEPRECATED_OVERRIDE_FEED);

        if (heartbeatSeconds == 0 || healthyAgeSeconds >= heartbeatSeconds || staleAgeSeconds <= heartbeatSeconds) {
            revert InvalidHeartbeatConfig();
        }

        address compliantFeed;
        address nonCompliantFeed;
        address mixedNonCompliantFeed;

        vm.startBroadcast(deployerPrivateKey);
        if (deployFeeds) {
            mixedNonCompliantFeed = address(
                new DemoMockV3Aggregator(
                    DEFAULT_DECIMALS, DEFAULT_STALE_ANSWER, _resolveUpdatedAt(staleAgeSeconds)
                )
            );
            nonCompliantFeed = deprecatedOverrideFeed;
            compliantFeed = address(
                new DemoMockV3Aggregator(
                DEFAULT_DECIMALS, DEFAULT_HEALTHY_ANSWER, _resolveUpdatedAt(healthyAgeSeconds)
                )
            );
        } else {
            compliantFeed = vm.envOr("SEPOLIA_COMPLIANT_FEED", address(0));
            nonCompliantFeed = vm.envOr("SEPOLIA_NON_COMPLIANT_FEED", deprecatedOverrideFeed);
            mixedNonCompliantFeed = vm.envOr("SEPOLIA_MIXED_NON_COMPLIANT_FEED", nonCompliantFeed);
        }

        if (compliantFeed == address(0) || nonCompliantFeed == address(0) || mixedNonCompliantFeed == address(0)) {
            revert ZeroAddress();
        }
        if (compliantFeed == mixedNonCompliantFeed) revert InvalidMixedFeedConfig();

        compliantProtocol = new DemoLendingProtocol(compliantFeed);
        nonCompliantProtocol = new DemoLendingProtocol(nonCompliantFeed);
        address[] memory mixedFeeds = new address[](2);
        mixedFeeds[0] = compliantFeed;
        mixedFeeds[1] = mixedNonCompliantFeed;
        mixedProtocol = new DemoMultiFeedProtocol(mixedFeeds);
        vm.stopBroadcast();

        _logAddress("DEMO_SEPOLIA_COMPLIANT_PROTOCOL", address(compliantProtocol));
        _logAddress("DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL", address(nonCompliantProtocol));
        _logAddress("DEMO_SEPOLIA_MIXED_PROTOCOL", address(mixedProtocol));
        _logAddress("DEMO_SEPOLIA_COMPLIANT_FEED", compliantFeed);
        _logAddress("DEMO_SEPOLIA_NON_COMPLIANT_FEED", nonCompliantFeed);
        _logAddress("DEMO_SEPOLIA_DEPRECATED_OVERRIDE_FEED", deprecatedOverrideFeed);
        _logAddress("DEMO_SEPOLIA_MIXED_NON_COMPLIANT_FEED", mixedNonCompliantFeed);
        _logAddress("DEMO_SEPOLIA_HEALTHY_HEARTBEAT_FEED", compliantFeed);
        _logAddress("DEMO_SEPOLIA_STALE_HEARTBEAT_FEED", mixedNonCompliantFeed);
        _logBool("DEMO_SEPOLIA_FEEDS_MUTABLE", deployFeeds);
        _logUint("DEMO_SEPOLIA_HEARTBEAT_SECONDS", heartbeatSeconds);
        _logUint("DEMO_SEPOLIA_HEALTHY_AGE_SECONDS", healthyAgeSeconds);
        _logUint("DEMO_SEPOLIA_STALE_AGE_SECONDS", staleAgeSeconds);
    }

    function _logAddress(string memory key, address value) internal pure {
        console2.log(string.concat(key, "=", vm.toString(value)));
    }

    function _logUint(string memory key, uint256 value) internal pure {
        console2.log(string.concat(key, "="), value);
    }

    function _logBool(string memory key, bool value) internal pure {
        console2.log(string.concat(key, "="), value);
    }

    function _resolveUpdatedAt(uint256 ageSeconds) internal view returns (uint256) {
        return block.timestamp > ageSeconds ? block.timestamp - ageSeconds : 1;
    }
}
