// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract OracleRegistry {
    enum RiskStatus {
        UNKNOWN,
        COMPLIANT,
        NON_COMPLIANT
    }

    struct Report {
        RiskStatus status;
        uint64 updatedAt;
        address reporter;
        string reason;
    }

    address public owner;

    mapping(address => bool) public isReporter;
    mapping(address => mapping(bytes32 => Report)) public reports;

    event OwnershipTransferred(address indexed previousOwner, address indexed newOwner);
    event ReporterUpdated(address indexed reporter, bool isAllowed);
    event OracleCompliant(address indexed protocol, bytes32 indexed oracleRef, address indexed reporter);
    event OracleNonCompliant(
        address indexed protocol,
        bytes32 indexed oracleRef,
        address indexed reporter,
        string reason
    );
    event OracleStatusUpdated(
        address indexed protocol,
        bytes32 indexed oracleRef,
        RiskStatus status,
        address indexed reporter,
        string reason
    );

    error Unauthorized();
    error ZeroAddress();
    error ZeroOracleRef();
    error EmptyReason();

    modifier onlyOwner() {
        if (msg.sender != owner) revert Unauthorized();
        _;
    }

    modifier onlyReporter() {
        if (!isReporter[msg.sender]) revert Unauthorized();
        _;
    }

    constructor(address[] memory initialReporters) {
        owner = msg.sender;
        emit OwnershipTransferred(address(0), msg.sender);

        uint256 reportersLength = initialReporters.length;
        for (uint256 i = 0; i < reportersLength; ++i) {
            _setReporter(initialReporters[i], true);
        }
    }

    function transferOwnership(address newOwner) external onlyOwner {
        if (newOwner == address(0)) revert ZeroAddress();

        emit OwnershipTransferred(owner, newOwner);
        owner = newOwner;
    }

    function setReporter(address reporter, bool isAllowed) external onlyOwner {
        _setReporter(reporter, isAllowed);
    }

    function setReporters(address[] calldata reporters, bool isAllowed) external onlyOwner {
        uint256 reportersLength = reporters.length;
        for (uint256 i = 0; i < reportersLength; ++i) {
            _setReporter(reporters[i], isAllowed);
        }
    }

    function reportCompliant(address protocol, bytes32 oracleRef) external onlyReporter {
        if (protocol == address(0)) revert ZeroAddress();
        if (oracleRef == bytes32(0)) revert ZeroOracleRef();

        reports[protocol][oracleRef] = Report({
            status: RiskStatus.COMPLIANT,
            updatedAt: uint64(block.timestamp),
            reporter: msg.sender,
            reason: ""
        });

        emit OracleCompliant(protocol, oracleRef, msg.sender);
        emit OracleStatusUpdated(protocol, oracleRef, RiskStatus.COMPLIANT, msg.sender, "");
    }

    function reportNonCompliant(address protocol, bytes32 oracleRef, string calldata reason) external onlyReporter {
        if (protocol == address(0)) revert ZeroAddress();
        if (oracleRef == bytes32(0)) revert ZeroOracleRef();
        if (bytes(reason).length == 0) revert EmptyReason();

        reports[protocol][oracleRef] = Report({
            status: RiskStatus.NON_COMPLIANT,
            updatedAt: uint64(block.timestamp),
            reporter: msg.sender,
            reason: reason
        });

        emit OracleNonCompliant(protocol, oracleRef, msg.sender, reason);
        emit OracleStatusUpdated(protocol, oracleRef, RiskStatus.NON_COMPLIANT, msg.sender, reason);
    }

    function addrToOracleRef(address feed) public pure returns (bytes32) {
        return bytes32(uint256(uint160(feed)));
    }

    function _setReporter(address reporter, bool isAllowed) internal {
        if (reporter == address(0)) revert ZeroAddress();

        isReporter[reporter] = isAllowed;
        emit ReporterUpdated(reporter, isAllowed);
    }
}
