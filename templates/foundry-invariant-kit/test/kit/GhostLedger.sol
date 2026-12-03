// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

/// @title GhostLedger — 链下镜像记账（可复用骨架）
/// @notice 用途：很多合约并不记录"累计值"（累计入金、累计授信、累计流出），
///         因此"抵押是否覆盖授信"这类不变式只能由测试侧对着事件与状态变化平行记账。
/// @dev 与具体协议无关；只提供记账原语，不含断言 —— 断言放在 DualTrack/spec 层。
///      约定：
///        credit = 事件口径的"授信"（链下据此发币/放款/记账的量）
///        debit  = 实际流出（真实资金离开托管合约的量）
///        outstanding = credit - debit，即"尚未兑付的授信"
abstract contract GhostLedger {
    /// @dev 累计授信（按事件口径，而非按实际到账口径）
    uint256 internal ghostCredit;
    /// @dev 累计实际流出
    uint256 internal ghostDebit;
    /// @dev 授信事件笔数（用于"每笔事件至多一次兑付"类不变式）
    uint256 internal ghostEvents;
    /// @dev 单笔最大授信额（用于估算攻击者可放大的倍数）
    uint256 internal ghostMaxSingle;

    function _credit(uint256 amount) internal {
        ghostCredit += amount;
        ghostEvents += 1;
        if (amount > ghostMaxSingle) ghostMaxSingle = amount;
    }

    function _debit(uint256 amount) internal {
        ghostDebit += amount;
    }

    /// @dev 尚未兑付的授信额 —— 抵押覆盖型不变式的右端
    function ghostOutstanding() internal view returns (uint256) {
        return ghostCredit - ghostDebit;
    }

    function _resetGhost() internal {
        ghostCredit = 0;
        ghostDebit = 0;
        ghostEvents = 0;
        ghostMaxSingle = 0;
    }
}
