// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice Minimal protocol contract used only for deterministic local demo discovery.
contract DemoLendingProtocol {
    address private immutable s_priceFeed;

    constructor(address feed) {
        s_priceFeed = feed;
    }

    /// @notice Zero-arg getter for abi-getter discovery in CRE workflow.
    function priceFeed() external view returns (address) {
        return s_priceFeed;
    }
}
