// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {Vm} from "./Vm.sol";

/// Hand-rolled assertion helpers. Every failure message names the invariant under test,
/// so a failing run doubles as the finding description.
abstract contract TestBase {
    Vm internal constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function assertEq(uint256 a, uint256 b, string memory what) internal pure {
        require(a == b, string.concat(what, ": uint mismatch"));
    }

    function assertEq(bytes32 a, bytes32 b, string memory what) internal pure {
        require(a == b, string.concat(what, ": bytes32 mismatch"));
    }

    function assertEq(address a, address b, string memory what) internal pure {
        require(a == b, string.concat(what, ": address mismatch"));
    }

    function assertTrue(bool v, string memory what) internal pure {
        require(v, string.concat(what, ": expected true"));
    }

    function assertFalse(bool v, string memory what) internal pure {
        require(!v, string.concat(what, ": expected false"));
    }

    function assertGe(uint256 a, uint256 b, string memory what) internal pure {
        require(a >= b, string.concat(what, ": expected >="));
    }
}
