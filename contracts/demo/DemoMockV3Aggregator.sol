// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice Minimal AggregatorV3-compatible feed for deterministic local demo runs.
contract DemoMockV3Aggregator {
    uint8 private immutable i_decimals;
    int256 private immutable i_answer;
    uint80 private immutable i_roundId;
    uint80 private immutable i_answeredInRound;
    uint256 private immutable i_startedAt;
    uint256 private immutable i_updatedAt;

    constructor(uint8 decimals_, int256 answer_, uint256 updatedAt_) {
        require(updatedAt_ > 0, "updatedAt must be > 0");

        i_decimals = decimals_;
        i_answer = answer_;
        i_roundId = 1;
        i_answeredInRound = 1;
        i_updatedAt = updatedAt_;
        i_startedAt = updatedAt_ > 1 ? updatedAt_ - 1 : updatedAt_;
    }

    function decimals() external view returns (uint8) {
        return i_decimals;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (i_roundId, i_answer, i_startedAt, i_updatedAt, i_answeredInRound);
    }
}
