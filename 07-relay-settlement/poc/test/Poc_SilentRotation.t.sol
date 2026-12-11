// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {TestBase} from "./TestBase.sol";
import {Vm} from "./Vm.sol";
import {RelayDepository} from "depository-evm/RelayDepository.sol";
import {RelayAllocator} from "relay-chain/RelayAllocator.sol";
import {RelayHub} from "relay-chain/RelayHub.sol";

/// M1 finding C2: `RelayDepository.setAllocator` is single-step, immediate and emits nothing.
/// A silent key rotation is therefore indistinguishable on-chain from no rotation at all.
contract PocSilentRotation is TestBase {
    RelayDepository internal dep;
    RelayAllocator internal allocator;
    RelayHub internal hub;

    address internal oldAllocator = address(0xA110CA7E);
    address internal newAllocator = address(0xBEEFCAFE);

    function setUp() public {
        dep = new RelayDepository(address(this), oldAllocator);
        hub = new RelayHub(address(this));
        allocator = new RelayAllocator(address(this), address(hub), address(0xBEEF));
    }

    /// No log at all is produced by the rotation.
    function test_setAllocatorEmitsNothing() public {
        vm.recordLogs();
        dep.setAllocator(newAllocator);
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertEq(dep.allocator(), newAllocator, "allocator changed");
        assertEq(logs.length, 0, "zero events emitted by the rotation");
    }

    /// Contrast: the Hub-side registry that decides what gets signed does emit, so at least
    /// that half of the trust surface is observable.
    function test_payloadBuilderRotationIsObservable() public {
        vm.recordLogs();
        allocator.setPayloadBuilder("ethereum", hex"1111111111111111111111111111111111111111", address(0x1234));
        Vm.Log[] memory logs = vm.getRecordedLogs();

        assertTrue(logs.length >= 1, "builder rotation emits at least one event");
    }

    /// The rotation itself needs only the owner key and takes effect in the same transaction.
    function test_rotationIsSingleStepAndImmediate() public {
        address before = dep.allocator();
        dep.setAllocator(newAllocator);
        assertTrue(before != dep.allocator(), "changed within one transaction");
        assertEq(dep.allocator(), newAllocator, "no delay, no acceptance step");
    }
}
