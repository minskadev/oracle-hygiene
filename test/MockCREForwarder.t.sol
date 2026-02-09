// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {OracleRegistryReceiver} from "../src/OracleRegistryReceiver.sol";
import {MockCREForwarder} from "../src/MockCREForwarder.sol";

contract MockCREForwarderTest is Test {
    bytes4 internal constant CRE_SIMULATOR_SELECTOR = 0x11289565;

    OracleRegistry internal registry;
    OracleRegistryReceiver internal receiver;
    MockCREForwarder internal forwarder;

    address internal owner = makeAddr("owner");
    address internal protocol = makeAddr("protocol");
    bytes32 internal oracleRef = bytes32("BTC-USD");

    function setUp() public {
        vm.startPrank(owner);
        registry = new OracleRegistry(new address[](0));
        forwarder = new MockCREForwarder();
        receiver = new OracleRegistryReceiver(address(registry), address(forwarder));
        registry.setReporter(address(receiver), true);
        vm.stopPrank();
    }

    function testDispatchForwardNonCompliant() public {
        bytes memory metadata = hex"01020304";
        bytes memory payload =
            abi.encodeCall(OracleRegistry.reportNonCompliant, (protocol, oracleRef, "DEPRECATED_FEED"));
        bytes memory wrappedReport = bytes.concat(metadata, payload);

        vm.prank(makeAddr("workflowEngine"));
        forwarder.dispatch(address(receiver), wrappedReport, hex"11");

        (OracleRegistry.RiskStatus status,, address reporter, string memory reason) =
            registry.reports(protocol, oracleRef);
        assertEq(uint256(status), uint256(OracleRegistry.RiskStatus.NON_COMPLIANT));
        assertEq(reporter, address(receiver));
        assertEq(reason, "DEPRECATED_FEED");
    }

    function testFallbackSelectorForwardCompliant() public {
        bytes memory metadata = hex"0102";
        bytes memory payload = abi.encodeCall(OracleRegistry.reportCompliant, (protocol, oracleRef));
        bytes memory wrappedReport = bytes.concat(metadata, payload);

        bytes memory callData =
            abi.encodeWithSelector(CRE_SIMULATOR_SELECTOR, address(receiver), wrappedReport, hex"1122");

        vm.prank(makeAddr("workflowEngine"));
        (bool success,) = address(forwarder).call(callData);
        assertTrue(success);

        (OracleRegistry.RiskStatus status,, address reporter,) = registry.reports(protocol, oracleRef);
        assertEq(uint256(status), uint256(OracleRegistry.RiskStatus.COMPLIANT));
        assertEq(reporter, address(receiver));
    }
}
