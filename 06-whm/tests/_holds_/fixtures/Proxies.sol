// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {Test} from "forge-std/Test.sol";

/// @notice Gives a test a UUPS proxy without pulling in OZ's proxy contracts.
/// @dev Every contract under audit calls `_disableInitializers()` in its constructor, so the
///      deployed implementation cannot be initialized — that is the point of the guard. A proxy is
///      a second address running the same runtime code with empty storage. Copying the code there
///      with `vm.etch` reproduces exactly what the proxy gives the logic: the initializer sees a
///      fresh `_initialized`, `address(this)` is the proxy, and storage writes land where they
///      would in production. No delegatecall is needed because the code already runs at that
///      address.
abstract contract WithProxies is Test {
    uint256 private _proxyNonce;

    function _proxyFor(address implementation) internal returns (address proxy) {
        _proxyNonce++;
        proxy = address(uint160(uint256(keccak256(abi.encode("whm-audit-proxy", _proxyNonce)))));
        vm.etch(proxy, implementation.code);
    }
}
