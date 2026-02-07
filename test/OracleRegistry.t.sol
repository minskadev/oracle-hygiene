// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {OracleRegistry} from "../src/OracleRegistry.sol";

contract OracleRegistryTest is Test {
    event OracleCompliant(address indexed protocol, bytes32 indexed oracleRef, address indexed reporter);
    event OracleNonCompliant(
        address indexed protocol,
        bytes32 indexed oracleRef,
        address indexed reporter,
        string reason
    );

    OracleRegistry internal registry;

    address internal reporter1 = makeAddr("reporter1");
    address internal reporter2 = makeAddr("reporter2");
    address internal attacker = makeAddr("attacker");
    address internal protocol = makeAddr("protocol");
    address internal feed = makeAddr("feed");
    bytes32 internal oracleRef = bytes32("BTC-USD");

    function setUp() public {
        address[] memory initialReporters = new address[](1);
        initialReporters[0] = reporter1;

        registry = new OracleRegistry(initialReporters);
    }

    function testInitialReporterIsAllowlisted() public view {
        assertTrue(registry.isReporter(reporter1));
    }

    function testOwnerCanSetReporter() public {
        registry.setReporter(reporter2, true);
        assertTrue(registry.isReporter(reporter2));

        registry.setReporter(reporter2, false);
        assertFalse(registry.isReporter(reporter2));
    }

    function testNonOwnerCannotSetReporter() public {
        vm.prank(attacker);
        vm.expectRevert(OracleRegistry.Unauthorized.selector);
        registry.setReporter(reporter2, true);
    }

    function testReporterCanReportCompliant() public {
        vm.warp(100);

        vm.expectEmit(true, true, true, true);
        emit OracleCompliant(protocol, oracleRef, reporter1);

        vm.prank(reporter1);
        registry.reportCompliant(protocol, oracleRef);

        (OracleRegistry.RiskStatus status, uint64 updatedAt, address reporter, string memory reason) =
            registry.reports(protocol, oracleRef);

        assertEq(uint256(status), uint256(OracleRegistry.RiskStatus.COMPLIANT));
        assertEq(updatedAt, uint64(block.timestamp));
        assertEq(reporter, reporter1);
        assertEq(reason, "");
    }

    function testReporterCanReportNonCompliant() public {
        vm.warp(200);
        string memory reason = "DEPRECATED_FEED";

        vm.expectEmit(true, true, true, true);
        emit OracleNonCompliant(protocol, oracleRef, reporter1, reason);

        vm.prank(reporter1);
        registry.reportNonCompliant(protocol, oracleRef, reason);

        (OracleRegistry.RiskStatus status, uint64 updatedAt, address reporter, string memory storedReason) =
            registry.reports(protocol, oracleRef);

        assertEq(uint256(status), uint256(OracleRegistry.RiskStatus.NON_COMPLIANT));
        assertEq(updatedAt, uint64(block.timestamp));
        assertEq(reporter, reporter1);
        assertEq(storedReason, reason);
    }

    function testNonReporterCannotReport() public {
        vm.prank(attacker);
        vm.expectRevert(OracleRegistry.Unauthorized.selector);
        registry.reportCompliant(protocol, oracleRef);
    }

    function testReportCompliantRevertsForZeroOracleRef() public {
        vm.prank(reporter1);
        vm.expectRevert(OracleRegistry.ZeroOracleRef.selector);
        registry.reportCompliant(protocol, bytes32(0));
    }

    function testReportNonCompliantRevertsForZeroOracleRef() public {
        vm.prank(reporter1);
        vm.expectRevert(OracleRegistry.ZeroOracleRef.selector);
        registry.reportNonCompliant(protocol, bytes32(0), "DEPRECATED_FEED");
    }

    function testAddrToOracleRef() public view {
        bytes32 converted = registry.addrToOracleRef(feed);
        assertEq(converted, bytes32(uint256(uint160(feed))));
    }
}
