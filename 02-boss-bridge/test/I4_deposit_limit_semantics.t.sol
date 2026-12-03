// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { BridgeFixture } from "./base/BridgeFixture.t.sol";

/// @title I4 — DEPOSIT_LIMIT 约束的是累计入金而非瞬时余额
/// @notice `L1BossBridge.sol:59` 判定的是 `balanceOf(vault) + amount`。
///         任何让 vault 余额下降的操作（出金）都会重新释放额度，
///         因此限额只是"瞬时余额上限"，不能作为资金规模的风险上限。
contract I4DepositLimitSemantics is BridgeFixture {
    // ---------------------------------------------------------------------
    // 正向断言：期望成立
    // ---------------------------------------------------------------------

    /// @dev 期望：累计入金不得超过 DEPOSIT_LIMIT。
    function test_I4_holds_limitCountsCumulativeDeposits() public {
        uint256 limit = tokenBridge.DEPOSIT_LIMIT();
        deal(address(token), user, 3 * limit);

        // 存满
        _depositAs(user, userInL2, limit);
        assertEq(token.balanceOf(address(vault)), limit);

        // 用 operator 签名把 vault 清空
        (uint8 v, bytes32 r, bytes32 s) = signWithdrawalMessage(withdrawalMessage(user, limit), operator.key);
        vm.prank(user);
        tokenBridge.withdrawTokensToL1(user, limit, v, r, s);
        _recordWithdrawal(limit);
        assertEq(token.balanceOf(address(vault)), 0);

        // 额度"复生"，再存满一次
        _depositAs(user, userInL2, limit);

        assertLe(ghostDeposited, limit, "I4: cumulative deposits must stay within DEPOSIT_LIMIT");
    }

    // ---------------------------------------------------------------------
    // 证伪
    // ---------------------------------------------------------------------

    /// @dev 复现：累计入金 2×limit，任一时刻 vault 余额都未超过 limit。
    function test_I4_poc_limitIsInstantaneousBalance() public {
        uint256 limit = tokenBridge.DEPOSIT_LIMIT();
        deal(address(token), user, 3 * limit);

        _depositAs(user, userInL2, limit);
        (uint8 v, bytes32 r, bytes32 s) = signWithdrawalMessage(withdrawalMessage(user, limit), operator.key);
        vm.prank(user);
        tokenBridge.withdrawTokensToL1(user, limit, v, r, s);
        _recordWithdrawal(limit);
        _depositAs(user, userInL2, limit);

        assertEq(ghostDeposited, 2 * limit, "cumulative deposits reached 2x limit");
        assertEq(token.balanceOf(address(vault)), limit, "instant balance still within limit");
        assertGt(ghostDeposited, limit, "limit was not a cumulative cap");
        assertEq(ghostDeposited - limit, limit, "limit headroom was fully recycled by one withdrawal");
    }
}
