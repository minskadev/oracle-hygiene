// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

interface IReceiver {
    function onReport(bytes calldata metadata, bytes calldata report) external;
}

/// @notice Local-only helper for CRE simulator runs on Anvil.
/// @dev CRE sends transactions to a forwarder entrypoint (selector 0x11289565)
///      with encoded report bytes that include metadata + payload. This contract
///      extracts the payload and forwards it to `receiver.onReport(metadata, payload)`.
contract MockCREForwarder {
    bytes4 public constant CRE_SIMULATOR_SELECTOR = 0x11289565;
    bytes4 internal constant REPORT_COMPLIANT_SELECTOR = bytes4(keccak256("reportCompliant(address,bytes32)"));
    bytes4 internal constant REPORT_NON_COMPLIANT_SELECTOR =
        bytes4(keccak256("reportNonCompliant(address,bytes32,string)"));

    error UnsupportedSelector(bytes4 selector);
    error InvalidReceiver(address receiver);
    error InvalidWrappedReport();
    error InvalidReportPayload();
    error ReceiverCallFailed(bytes data);

    event Forwarded(address indexed receiver, bytes4 indexed payloadSelector);

    fallback() external payable {
        if (msg.sig != CRE_SIMULATOR_SELECTOR) revert UnsupportedSelector(msg.sig);

        (address receiver, bytes memory wrappedReport, bytes memory signatures) =
            abi.decode(msg.data[4:], (address, bytes, bytes));

        _dispatch(receiver, wrappedReport, signatures);
    }

    receive() external payable {
        revert UnsupportedSelector(msg.sig);
    }

    function dispatch(address receiver, bytes calldata wrappedReport, bytes calldata signatures) external {
        _dispatch(receiver, wrappedReport, signatures);
    }

    function _dispatch(address receiver, bytes memory wrappedReport, bytes memory signatures) internal {
        if (receiver == address(0)) revert InvalidReceiver(receiver);
        if (wrappedReport.length < 5) revert InvalidWrappedReport();

        // For local simulation we only need the actual payload. Signatures are ignored.
        signatures;

        uint256 payloadOffset = _findPayloadOffset(wrappedReport);
        bytes memory metadata = _slice(wrappedReport, 0, payloadOffset);
        bytes memory payload = _slice(wrappedReport, payloadOffset, wrappedReport.length);

        (bool success, bytes memory returnData) =
            receiver.call(abi.encodeWithSelector(IReceiver.onReport.selector, metadata, payload));
        if (!success) {
            if (returnData.length == 0) revert ReceiverCallFailed(returnData);

            assembly ("memory-safe") {
                revert(add(returnData, 32), mload(returnData))
            }
        }

        bytes4 payloadSelector;
        assembly ("memory-safe") {
            payloadSelector := shr(224, mload(add(payload, 32)))
        }
        emit Forwarded(receiver, payloadSelector);
    }

    function _findPayloadOffset(bytes memory wrappedReport) internal pure returns (uint256 offset) {
        uint256 reportLength = wrappedReport.length;
        for (uint256 i = 0; i + 4 <= reportLength; ++i) {
            bytes4 selector = bytes4(
                (uint32(uint8(wrappedReport[i])) << 24) | (uint32(uint8(wrappedReport[i + 1])) << 16)
                    | (uint32(uint8(wrappedReport[i + 2])) << 8) | uint32(uint8(wrappedReport[i + 3]))
            );

            if (selector == REPORT_COMPLIANT_SELECTOR || selector == REPORT_NON_COMPLIANT_SELECTOR) {
                return i;
            }
        }

        revert InvalidReportPayload();
    }

    function _slice(bytes memory data, uint256 start, uint256 end) internal pure returns (bytes memory output) {
        if (end < start || end > data.length) revert InvalidWrappedReport();

        uint256 outputLength = end - start;
        output = new bytes(outputLength);
        for (uint256 i = 0; i < outputLength; ++i) {
            output[i] = data[start + i];
        }
    }
}
