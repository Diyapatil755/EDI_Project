// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title Attendance
/// @notice Anchors employee check-in/check-out events on-chain.
///
/// Design notes:
/// - The contract never sees a raw employee identity. The relay backend
///   hashes the Firebase UID (keccak256) before submitting, so on-chain
///   data cannot be reverse-mapped to a person without the relay's DB.
/// - Only one address (`relayer`) may write. That is the backend service's
///   wallet, which has already verified the employee's Firebase ID token
///   and geofence/liveness evidence off-chain before calling this contract.
///   Employees never interact with this contract directly and never pay gas.
/// - Attendance "days" are grouped in IST (UTC+5:30), not UTC. This fixes a
///   real bug in the original design: a check-out submitted shortly after
///   midnight IST would land in a different UTC calendar day than its
///   matching check-in, so a same-day-pairing check done elsewhere would
///   see an orphaned check-out. Grouping by IST day on-chain removes the
///   need for any client/relay-side timezone correction.
contract Attendance {
    address public owner;
    address public relayer;

    int256 private constant IST_OFFSET_SECONDS = 19800; // +5:30

    enum AttendanceType {
        CHECK_IN,
        CHECK_OUT
    }

    struct Record {
        uint256 timestamp;
        bool recorded;
    }

    // day (IST) => uidHash => type => record
    mapping(uint256 => mapping(bytes32 => mapping(AttendanceType => Record)))
        private records;

    event RelayerUpdated(
        address indexed previousRelayer,
        address indexed newRelayer
    );
    event AttendanceAnchored(
        bytes32 indexed uidHash,
        AttendanceType indexed attendanceType,
        uint256 indexed day,
        uint256 timestamp
    );

    error NotOwner();
    error NotRelayer();
    error ZeroAddress();
    error AlreadyRecorded();

    modifier onlyOwner() {
        if (msg.sender != owner) revert NotOwner();
        _;
    }

    modifier onlyRelayer() {
        if (msg.sender != relayer) revert NotRelayer();
        _;
    }

    constructor(address _relayer) {
        if (_relayer == address(0)) revert ZeroAddress();
        owner = msg.sender;
        relayer = _relayer;
        emit RelayerUpdated(address(0), _relayer);
    }

    /// @notice Rotates the relayer wallet. Only the deployer/owner may do
    /// this, e.g. if the backend's hot wallet needs to change.
    function setRelayer(address newRelayer) external onlyOwner {
        if (newRelayer == address(0)) revert ZeroAddress();
        emit RelayerUpdated(relayer, newRelayer);
        relayer = newRelayer;
    }

    /// @notice Anchors one attendance event. Callable only by the relayer.
    /// @param uidHash keccak256(utf8(firebaseUid)) — never the raw uid.
    /// @param attendanceType CHECK_IN (0) or CHECK_OUT (1).
    /// @param timestamp client-reported unix seconds; stored as a label
    /// only. `block.timestamp` (not this value) decides which on-chain
    /// IST day the record is filed under, so a malicious/incorrect client
    /// timestamp can't be used to dodge the once-per-day guard.
    /// @return day the IST day index the record was filed under.
    function anchorAttendance(
        bytes32 uidHash,
        AttendanceType attendanceType,
        uint256 timestamp
    ) external onlyRelayer returns (uint256 day) {
        day = currentDay();
        Record storage rec = records[day][uidHash][attendanceType];
        if (rec.recorded) revert AlreadyRecorded();

        rec.recorded = true;
        rec.timestamp = timestamp;

        emit AttendanceAnchored(uidHash, attendanceType, day, timestamp);
    }

    /// @notice IST day index = days since Unix epoch, shifted by +5:30,
    /// evaluated at the current block time.
    function currentDay() public view returns (uint256) {
        return dayFor(block.timestamp);
    }

    /// @notice IST day index for an arbitrary unix-seconds timestamp.
    function dayFor(uint256 unixSeconds) public pure returns (uint256) {
        return uint256(int256(unixSeconds) + IST_OFFSET_SECONDS) / 1 days;
    }

    function wasRecorded(
        bytes32 uidHash,
        AttendanceType attendanceType,
        uint256 day
    ) external view returns (bool) {
        return records[day][uidHash][attendanceType].recorded;
    }

    function getRecordTimestamp(
        bytes32 uidHash,
        AttendanceType attendanceType,
        uint256 day
    ) external view returns (uint256) {
        return records[day][uidHash][attendanceType].timestamp;
    }
}
