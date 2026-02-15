// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @notice Minimal AggregatorV3-compatible feed for deterministic local demo runs.
contract DemoMockV3Aggregator {
    uint8 private immutable i_decimals;
    uint80 private immutable i_roundId;
    uint80 private immutable i_answeredInRound;
    address private immutable i_owner;

    int256 private s_answer;
    uint256 private s_startedAt;
    uint256 private s_updatedAt;

    error Unauthorized();
    error InvalidTimestamp();

    modifier onlyOwner() {
        if (msg.sender != i_owner) revert Unauthorized();
        _;
    }

    constructor(uint8 decimals_, int256 answer_, uint256 updatedAt_) {
        require(updatedAt_ > 0, "updatedAt must be > 0");

        i_decimals = decimals_;
        i_roundId = 1;
        i_answeredInRound = 1;
        i_owner = msg.sender;

        s_answer = answer_;
        s_updatedAt = updatedAt_;
        s_startedAt = updatedAt_ > 1 ? updatedAt_ - 1 : updatedAt_;
    }

    function decimals() external view returns (uint8) {
        return i_decimals;
    }

    /// @notice Demo-only helper to simulate feed freshness remediation.
    function setUpdatedAt(uint256 updatedAt_) external onlyOwner {
        if (updatedAt_ == 0) revert InvalidTimestamp();
        s_updatedAt = updatedAt_;
        s_startedAt = updatedAt_ > 1 ? updatedAt_ - 1 : updatedAt_;
    }

    /// @notice Demo-only helper to adjust answer while preserving AggregatorV3 shape.
    function setAnswer(int256 answer_) external onlyOwner {
        s_answer = answer_;
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return (i_roundId, s_answer, s_startedAt, s_updatedAt, i_answeredInRound);
    }
}
