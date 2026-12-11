// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/// Minimal cheatcode surface. Deliberately hand-written instead of pulling forge-std,
/// so the PoC project has exactly one external dependency (OpenZeppelin, which the
/// contracts under test import themselves).
interface Vm {
    struct Log {
        bytes32[] topics;
        bytes data;
        address emitter;
    }

    function prank(address sender) external;
    function startPrank(address sender) external;
    function stopPrank() external;
    function deal(address account, uint256 balance) external;
    function warp(uint256 timestamp) external;
    function roll(uint256 blockNumber) external;
    function recordLogs() external;
    function getRecordedLogs() external returns (Log[] memory);
    function expectRevert(bytes calldata revertData) external;
    function expectRevert() external;
    function label(address account, string calldata name) external;
    function addr(uint256 privateKey) external returns (address);
    function sign(uint256 privateKey, bytes32 digest) external returns (uint8 v, bytes32 r, bytes32 s);
    function etch(address target, bytes calldata newRuntimeBytecode) external;
    function getCode(address target) external view returns (bytes memory);
}

library VmSafe {
    address internal constant ADDR = address(uint160(uint256(keccak256("hevm cheat code"))));
}

function vm() pure returns (Vm) {
    return Vm(VmSafe.ADDR);
}
