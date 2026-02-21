// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice Minimal multi-feed protocol used for deterministic demo discovery.
contract DemoMultiFeedProtocol {
    address[] private s_feeds;

    error EmptyFeeds();
    error ZeroAddress();
    error IndexOutOfBounds();

    constructor(address[] memory feeds_) {
        if (feeds_.length == 0) revert EmptyFeeds();
        for (uint256 i = 0; i < feeds_.length; i++) {
            address feed = feeds_[i];
            if (feed == address(0)) revert ZeroAddress();
            s_feeds.push(feed);
        }
    }

    /// @notice Indexed feed getter for abi-getter and protocol demo adapters.
    function feeds(uint256 index) external view returns (address) {
        if (index >= s_feeds.length) revert IndexOutOfBounds();
        return s_feeds[index];
    }

    /// @notice Feed count for indexed iteration.
    function feedCount() external view returns (uint256) {
        return s_feeds.length;
    }
}
