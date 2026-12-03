// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

import { GhostLedger } from "./GhostLedger.sol";
import { LogTools } from "./LogTools.sol";

/// @title InvariantKitBase — 双轨不变式测试基类（可复用骨架）
/// @notice 双轨约定（整套脚手架的核心）：
///           `test_Ix_holds_*`  —— 把不变式写成"应当成立"的正向断言。
///                                 **跑红 = 证伪成功**，失败信息本身就是反例。
///           `test_Ix_poc_*`    —— 把违反态写成确定性复现（固定地址、固定金额、固定调用序）。
///                                 **跑绿 = 证据成立**，可直接进报告。
///         只留红灯说明不了怎么破的；只留 PoC 又说明不了对应哪条不变式。
abstract contract InvariantKitBase is Test, GhostLedger, LogTools {
    // ---- 标准演员表：可覆盖，不要在每个用例里重新 makeAddr ----
    address internal deployer = makeAddr("deployer");
    address internal alice = makeAddr("alice");
    address internal bob = makeAddr("bob");
    /// @dev 无特权攻击者：只允许调用外部可见函数
    address internal attacker = makeAddr("attacker");
    /// @dev 签名方（operator / relayer / keeper）
    Account internal operator = makeAccount("operator");

    /// @dev 被测系统（System Under Test）
    address internal sut;
    /// @dev 抵押资产（ERC20）
    address internal asset;

    /// @notice 子合约必须实现：部署资产 + SUT + 必要的角色登记
    function _deploySystem() internal virtual;

    function setUp() public virtual {
        _deploySystem();
        _resetGhost();
    }

    // ------------------------------------------------------------------
    // 资产与余额
    // ------------------------------------------------------------------

    function _fund(address who, uint256 amount) internal {
        deal(asset, who, amount);
    }

    function _balanceOf(address who) internal view returns (uint256) {
        return IERC20(asset).balanceOf(who);
    }

    // ------------------------------------------------------------------
    // 双轨工具
    // ------------------------------------------------------------------

    /// @notice 断言"抵押覆盖未兑付授信" —— 最常用的一条不变式
    /// @dev 非 view：forge-std 的断言会写日志
    function _assertCollateralCoversCredit(string memory label) internal {
        assertGe(_balanceOf(sut), ghostOutstanding(), label);
    }

    /// @notice 断言攻击被拦截（用于修复验证 / 负向用例）
    function _mustRevert(address target, bytes memory data, string memory label) internal {
        (bool ok,) = target.call(data);
        assertFalse(ok, label);
    }

    /// @notice 断言攻击被"特定错误"拦截 —— 比"挂了"更有证明力
    function _mustRevertWith(address target, bytes memory data, bytes4 selector, string memory label) internal {
        (bool ok, bytes memory ret) = target.call(data);
        assertFalse(ok, label);
        assertEq(_selectorOf(ret), selector, string.concat(label, " (wrong error)"));
    }

    /// @notice 断言某个函数选择器已不存在（删功能型修复的验证方式）
    function _mustNotExist(address target, bytes memory data, string memory label) internal {
        (bool ok,) = target.call(data);
        assertFalse(ok, label);
    }

    function _selectorOf(bytes memory ret) private pure returns (bytes4 out) {
        if (ret.length < 4) return bytes4(0);
        assembly {
            out := mload(add(ret, 0x20))
        }
    }
}
