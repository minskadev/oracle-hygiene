// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IERC165 {
    function supportsInterface(bytes4 interfaceId) external view returns (bool);
}

interface IReceiver is IERC165 {
    function onReport(bytes calldata metadata, bytes calldata report) external;
}

contract OracleRegistryReceiver is IReceiver {
    address public immutable REGISTRY;
    address public immutable TRUSTED_CALLER;
    bytes4 internal constant REPORT_COMPLIANT_SELECTOR = bytes4(keccak256("reportCompliant(address,bytes32)"));
    bytes4 internal constant REPORT_NON_COMPLIANT_SELECTOR =
        bytes4(keccak256("reportNonCompliant(address,bytes32,string)"));

    error ZeroAddress();
    error UnauthorizedCaller(address caller);
    error InvalidReportPayloadLength(uint256 length);
    error UnsupportedReportSelector(bytes4 selector);
    error ForwardedCallFailed(bytes data);

    constructor(address registryAddress, address trustedCallerAddress) {
        if (registryAddress == address(0)) revert ZeroAddress();

        REGISTRY = registryAddress;
        TRUSTED_CALLER = trustedCallerAddress;
    }

    function onReport(bytes calldata, bytes calldata report) external override {
        if (TRUSTED_CALLER != address(0) && msg.sender != TRUSTED_CALLER) {
            revert UnauthorizedCaller(msg.sender);
        }

        if (report.length < 4) revert InvalidReportPayloadLength(report.length);

        bytes4 selector = bytes4(report[:4]);
        if (selector != REPORT_COMPLIANT_SELECTOR && selector != REPORT_NON_COMPLIANT_SELECTOR) {
            revert UnsupportedReportSelector(selector);
        }

        (bool success, bytes memory returnData) = REGISTRY.call(report);
        if (!success) {
            if (returnData.length == 0) revert ForwardedCallFailed(returnData);

            assembly ("memory-safe") {
                revert(add(returnData, 32), mload(returnData))
            }
        }
    }

    function supportsInterface(bytes4 interfaceId) external pure override returns (bool) {
        return interfaceId == type(IERC165).interfaceId || interfaceId == type(IReceiver).interfaceId;
    }
}
