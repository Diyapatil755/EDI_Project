// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import {Script, console} from "forge-std/Script.sol";
import {Attendance} from "../src/Attendance.sol";

/// Deploys Attendance.sol. The relayer address is read from the
/// RELAYER_ADDRESS env var if set, otherwise it defaults to the deployer's
/// own address (fine for a single-wallet student project where the same
/// key both deploys the contract and runs the relay service).
contract DeployAttendance is Script {
    function run() external returns (Attendance) {
        uint256 deployerKey = vm.envUint("PRIVATE_KEY");
        address deployer = vm.addr(deployerKey);
        address relayer = vm.envOr("RELAYER_ADDRESS", deployer);

        vm.startBroadcast(deployerKey);
        Attendance att = new Attendance(relayer);
        vm.stopBroadcast();

        console.log("Attendance deployed at:", address(att));
        console.log("Owner:", att.owner());
        console.log("Relayer:", att.relayer());

        return att;
    }
}
