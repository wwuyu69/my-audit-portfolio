// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

/// @title FalseReturnToken
/// @notice 返回 false 而不 revert 的 ERC20。用于验证基线 `L1BossBridge.sol:62`
///         `token.transferFrom(...)` 丢弃返回值的行为：转账失败不会阻断入金流程。
/// @dev 严格 out-of-scope 的 weird-ERC20，仅作为威胁模型里"TokenFactory 可部署任意字节码"
///      这一显式假设的测试替身，不参与主流程判定。
contract FalseReturnToken is IERC20 {
    uint256 private _totalSupply;
    mapping(address account => uint256 balance) private _balances;
    mapping(address owner => mapping(address spender => uint256 amount)) private _allowances;

    function totalSupply() external view returns (uint256) {
        return _totalSupply;
    }

    function balanceOf(address account) external view returns (uint256) {
        return _balances[account];
    }

    /// @dev 恒定返回 false，且不做任何状态变更
    function transfer(address, uint256) external pure returns (bool) {
        return false;
    }

    function allowance(address owner, address spender) external view returns (uint256) {
        return _allowances[owner][spender];
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        _allowances[msg.sender][spender] = amount;
        return true;
    }

    /// @dev 恒定返回 false，且不做任何状态变更
    function transferFrom(address, address, uint256) external pure returns (bool) {
        return false;
    }

    function mint(address account, uint256 amount) external {
        _balances[account] += amount;
        _totalSupply += amount;
    }
}
