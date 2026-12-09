// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Test} from "forge-std/Test.sol";
import {Attendance} from "../src/Attendance.sol";

contract AttendanceTest is Test {
    Attendance att;
    address owner = address(this);
    address relayer = address(0xBEEF);
    address other = address(0xCAFE);

    bytes32 constant UID_HASH = keccak256("some-firebase-uid");

    function setUp() public {
        att = new Attendance(relayer);
    }

    function test_InitialState() public view {
        assertEq(att.owner(), owner);
        assertEq(att.relayer(), relayer);
    }

    function test_RevertWhen_ConstructedWithZeroRelayer() public {
        vm.expectRevert(Attendance.ZeroAddress.selector);
        new Attendance(address(0));
    }

    function test_RelayerCanAnchorCheckIn() public {
        vm.prank(relayer);
        uint256 day = att.anchorAttendance(
            UID_HASH,
            Attendance.AttendanceType.CHECK_IN,
            block.timestamp
        );

        assertTrue(
            att.wasRecorded(UID_HASH, Attendance.AttendanceType.CHECK_IN, day)
        );
        assertEq(
            att.getRecordTimestamp(
                UID_HASH,
                Attendance.AttendanceType.CHECK_IN,
                day
            ),
            block.timestamp
        );
    }

    function test_RevertWhen_NonRelayerAnchors() public {
        vm.prank(other);
        vm.expectRevert(Attendance.NotRelayer.selector);
        att.anchorAttendance(
            UID_HASH,
            Attendance.AttendanceType.CHECK_IN,
            block.timestamp
        );
    }

    function test_RevertWhen_DoubleAnchorSameDaySameType() public {
        vm.startPrank(relayer);
        att.anchorAttendance(
            UID_HASH,
            Attendance.AttendanceType.CHECK_IN,
            block.timestamp
        );
        vm.expectRevert(Attendance.AlreadyRecorded.selector);
        att.anchorAttendance(
            UID_HASH,
            Attendance.AttendanceType.CHECK_IN,
            block.timestamp
        );
        vm.stopPrank();
    }

    function test_CheckInAndCheckOutSameDayBothSucceed() public {
        vm.startPrank(relayer);
        att.anchorAttendance(
            UID_HASH,
            Attendance.AttendanceType.CHECK_IN,
            block.timestamp
        );
        att.anchorAttendance(
            UID_HASH,
            Attendance.AttendanceType.CHECK_OUT,
            block.timestamp + 8 hours
        );
        vm.stopPrank();
    }

    /// @dev This is the bug the on-chain IST day grouping fixes. Plain
    /// `block.timestamp / 1 days` buckets by the UTC calendar day, and the
    /// UTC day rolls over at 00:00 UTC — which is 05:30 AM IST, right in
    /// the middle of an IST calendar day. So two timestamps 20 minutes
    /// apart straddling that UTC midnight (23:50 UTC / 00:10 UTC) are
    /// 05:20 AM IST and 05:40 AM IST — the SAME IST calendar day — but a
    /// UTC-day bucketing would wrongly split them into two different
    /// "days". Our IST-shifted `dayFor` must keep them together.
    function test_ISTDayGroupingAcrossUTCMidnight() public {
        uint256 utcMidnight = 1_767_225_600; // 2026-01-01 00:00:00 UTC
        uint256 justBeforeUtcMidnight = utcMidnight - 10 minutes; // 23:50 UTC, Dec 31 (05:20 IST, Jan 1)
        uint256 justAfterUtcMidnight = utcMidnight + 10 minutes; // 00:10 UTC, Jan 1 (05:40 IST, Jan 1)

        assertEq(
            att.dayFor(justBeforeUtcMidnight),
            att.dayFor(justAfterUtcMidnight)
        );

        // Sanity check: naive UTC-day bucketing (what the old contract did)
        // WOULD have split these into two different days — proving this is
        // a real fix, not a redundant check.
        assertTrue(
            justBeforeUtcMidnight / 1 days != justAfterUtcMidnight / 1 days
        );
    }

    function test_OwnerCanRotateRelayer() public {
        att.setRelayer(other);
        assertEq(att.relayer(), other);
    }

    function test_RevertWhen_NonOwnerRotatesRelayer() public {
        vm.prank(other);
        vm.expectRevert(Attendance.NotOwner.selector);
        att.setRelayer(other);
    }

    function test_RevertWhen_RelayerRotatedToZero() public {
        vm.expectRevert(Attendance.ZeroAddress.selector);
        att.setRelayer(address(0));
    }
}
