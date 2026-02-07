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

    error ZeroAddress();
    error UnauthorizedCaller(address caller);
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
