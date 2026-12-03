// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

/// @title GhostLedger
/// @notice 链下镜像记账。基线合约既不记录累计入金，也不记录累计出金，
///         因此不变式判定只能靠测试侧对着 `Deposit` 事件与提款执行做平行记账。
/// @dev 本文件只提供记账原语，不含断言；断言写在 I1/I4 等测试文件中。
abstract contract GhostLedger {
    /// @dev 累计入金（按事件口径，而非按实际到账口径）
    uint256 internal ghostDeposited;
    /// @dev 累计出金（按提款成功口径）
    uint256 internal ghostWithdrawn;
    /// @dev 入金笔数，用于 I2 的"每笔 deposit 唯一性"讨论
    uint256 internal ghostDepositCount;

    function _recordDeposit(uint256 amount) internal {
        ghostDeposited += amount;
        ghostDepositCount += 1;
    }

    function _recordWithdrawal(uint256 amount) internal {
        ghostWithdrawn += amount;
    }

    /// @dev 尚未出金的入金累计额 —— I1 的右端
    function ghostUnwithdrawn() internal view returns (uint256) {
        return ghostDeposited - ghostWithdrawn;
    }

    function _resetGhostLedger() internal {
        ghostDeposited = 0;
        ghostWithdrawn = 0;
        ghostDepositCount = 0;
    }
}
