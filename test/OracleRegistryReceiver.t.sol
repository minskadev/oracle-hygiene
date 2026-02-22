// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";
import {OracleRegistryReceiver} from "../src/OracleRegistryReceiver.sol";

contract OracleRegistryReceiverTest is Test {
    OracleRegistry internal registry;
    OracleRegistryReceiver internal receiver;

    address internal owner = makeAddr("owner");
    address internal trustedCaller = makeAddr("trustedCaller");
    address internal protocol = makeAddr("protocol");
    bytes32 internal oracleRef = bytes32("BTC-USD");

    function setUp() public {
        vm.prank(owner);
        registry = new OracleRegistry(new address[](0));

        vm.prank(owner);
        receiver = new OracleRegistryReceiver(address(registry), trustedCaller);

        vm.prank(owner);
        registry.setReporter(address(receiver), true);
    }

    function testOnReportForwardsCompliantCall() public {
        bytes memory reportData = abi.encodeCall(OracleRegistry.reportCompliant, (protocol, oracleRef));

        vm.prank(trustedCaller);
        receiver.onReport("", reportData);

        (OracleRegistry.RiskStatus status, uint64 updatedAt, address reporter, string memory reason) =
            registry.reports(protocol, oracleRef);

        assertEq(uint256(status), uint256(OracleRegistry.RiskStatus.COMPLIANT));
        assertGt(updatedAt, 0);
        assertEq(reporter, address(receiver));
        assertEq(reason, "");
    }

    function testOnReportForwardsNonCompliantCall() public {
        string memory issue = "DEPRECATED_FEED";
        bytes memory reportData = abi.encodeCall(OracleRegistry.reportNonCompliant, (protocol, oracleRef, issue));

        vm.prank(trustedCaller);
        receiver.onReport("", reportData);

        (OracleRegistry.RiskStatus status,, address reporter, string memory reason) =
            registry.reports(protocol, oracleRef);

        assertEq(uint256(status), uint256(OracleRegistry.RiskStatus.NON_COMPLIANT));
        assertEq(reporter, address(receiver));
        assertEq(reason, issue);
    }

    function testOnReportRevertsForUnauthorizedCaller() public {
        bytes memory reportData = abi.encodeCall(OracleRegistry.reportCompliant, (protocol, oracleRef));

        vm.prank(makeAddr("attacker"));
        vm.expectRevert(
            abi.encodeWithSelector(OracleRegistryReceiver.UnauthorizedCaller.selector, makeAddr("attacker"))
        );
        receiver.onReport("", reportData);
    }

    function testOnReportRevertsForShortPayload() public {
        vm.prank(trustedCaller);
        vm.expectRevert(abi.encodeWithSelector(OracleRegistryReceiver.InvalidReportPayloadLength.selector, 3));
        receiver.onReport("", hex"010203");
    }

    function testOnReportRevertsForUnsupportedSelector() public {
        bytes memory reportData = abi.encodeWithSelector(bytes4(keccak256("setReporter(address,bool)")), protocol, true);

        vm.prank(trustedCaller);
        vm.expectRevert(
            abi.encodeWithSelector(
                OracleRegistryReceiver.UnsupportedReportSelector.selector,
                bytes4(keccak256("setReporter(address,bool)"))
            )
        );
        receiver.onReport("", reportData);
    }
}
