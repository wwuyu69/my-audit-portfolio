// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

import { BridgeFixture } from "./base/BridgeFixture.t.sol";

/// @title I6 — 只有 vault 的 owner（bridge）可动用 vault 资金
/// @notice 这是七条不变式里唯一**成立**的一条：`L1Vault` 的资金移动入口只有
///         `approveTo`（onlyOwner），而 bridge 对该额度是 `type(uint256).max`。
///         成立的同时也给出了代价：bridge 被攻破 = 金库全额损失。
contract I6VaultOwnership is BridgeFixture {
    // ---------------------------------------------------------------------
    // 正向断言：期望成立（本文件唯一的绿线）
    // ---------------------------------------------------------------------

    function test_I6_holds_onlyOwnerCanMoveVaultFunds() public {
        // 1) 非 owner 无法改授权
        vm.prank(attacker);
        vm.expectRevert(abi.encodeWithSelector(Ownable.OwnableUnauthorizedAccount.selector, attacker));
        vault.approveTo(attacker, type(uint256).max);

        // 2) EOA 无授权无法直接搬走 vault 资金
        _depositAs(user, userInL2, 10e18);
        vm.prank(attacker);
        vm.expectRevert();
        token.transferFrom(address(vault), attacker, 1e18);

        // 3) vault 的 owner 只能是 bridge
        assertEq(vault.owner(), address(tokenBridge), "vault owner must be the bridge");
        assertEq(token.balanceOf(address(vault)), 10e18, "vault funds intact");
    }

    // ---------------------------------------------------------------------
    // 成立性的代价（非违反，仅量化敞口）
    // ---------------------------------------------------------------------

    /// @dev 复现：bridge 对 vault 的额度是无限的，一份有效签名即可全额搬空。
    ///      说明 I6 的"成立"不构成资金安全保障，护栏实际落在 I3 的签名体系上。
    function test_I6_poc_infiniteAllowanceMakesVaultAllOrNothing() public {
        _depositAs(user, userInL2, 10e18);
        uint256 locked = token.balanceOf(address(vault));

        assertEq(
            token.allowance(address(vault), address(tokenBridge)),
            type(uint256).max,
            "bridge holds unbounded allowance over vault"
        );

        bytes memory message =
            abi.encode(address(token), 0, abi.encodeCall(IERC20.transferFrom, (address(vault), attacker, locked)));
        (uint8 v, bytes32 r, bytes32 s) = signWithdrawalMessage(message, operator.key);
        tokenBridge.sendToL1(v, r, s, message);

        assertEq(token.balanceOf(attacker), locked, "single signature moved the whole vault");
        assertEq(token.balanceOf(address(vault)), 0);
    }
}
