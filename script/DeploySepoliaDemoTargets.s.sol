// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console2} from "forge-std/Script.sol";
import {DemoLendingProtocol} from "../contracts/demo/DemoLendingProtocol.sol";

contract DeploySepoliaDemoTargets is Script {
    uint256 internal constant SEPOLIA_CHAIN_ID = 11155111;

    // Must match fixtures in:
    // - cre/data/feeds/11155111.json
    // - cre/data/feeds/heartbeats/11155111.json
    address internal constant DEFAULT_COMPLIANT_FEED = 0x694AA1769357215DE4FAC081bf1f309aDC325306;
    address internal constant DEFAULT_NON_COMPLIANT_FEED = 0x1b44F3514812d835EB1BDB0acB33d3fA3351Ee43;

    error UnsupportedChain(uint256 chainId);
    error ZeroAddress();

    function run()
        external
        returns (DemoLendingProtocol compliantProtocol, DemoLendingProtocol nonCompliantProtocol)
    {
        if (block.chainid != SEPOLIA_CHAIN_ID) revert UnsupportedChain(block.chainid);

        uint256 deployerPrivateKey = vm.envUint("TESTNET_PRIVATE_KEY");
        address compliantFeed = vm.envOr("SEPOLIA_COMPLIANT_FEED", DEFAULT_COMPLIANT_FEED);
        address nonCompliantFeed = vm.envOr("SEPOLIA_NON_COMPLIANT_FEED", DEFAULT_NON_COMPLIANT_FEED);

        if (compliantFeed == address(0) || nonCompliantFeed == address(0)) revert ZeroAddress();

        vm.startBroadcast(deployerPrivateKey);
        compliantProtocol = new DemoLendingProtocol(compliantFeed);
        nonCompliantProtocol = new DemoLendingProtocol(nonCompliantFeed);
        vm.stopBroadcast();

        _logAddress("DEMO_SEPOLIA_COMPLIANT_PROTOCOL", address(compliantProtocol));
        _logAddress("DEMO_SEPOLIA_NON_COMPLIANT_PROTOCOL", address(nonCompliantProtocol));
        _logAddress("DEMO_SEPOLIA_COMPLIANT_FEED", compliantFeed);
        _logAddress("DEMO_SEPOLIA_NON_COMPLIANT_FEED", nonCompliantFeed);
    }

    function _logAddress(string memory key, address value) internal pure {
        console2.log(string.concat(key, "=", vm.toString(value)));
    }
}
