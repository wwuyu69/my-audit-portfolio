// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

/// @title ReturnsFalseERC20 — 返回 false 而不 revert 的代币
/// @notice 用于证伪"调用方检查了转账返回值"这一假设。若目标合约用裸
///         `token.transferFrom(...)` 且丢弃返回值，本代币可使"零到账 + 事件照发"成立。
/// @dev 属 weird-ERC20；只在研究"输入校验缺失"时作为测试替身使用。
contract ReturnsFalseERC20 is IERC20 {
    uint256 private _totalSupply;
    mapping(address account => uint256 balance) private _balances;
    mapping(address owner => mapping(address spender => uint256 amount)) private _allowances;

    function totalSupply() external view returns (uint256) {
        return _totalSupply;
    }

    function balanceOf(address account) external view returns (uint256) {
        return _balances[account];
    }

    function allowance(address owner, address spender) external view returns (uint256) {
        return _allowances[owner][spender];
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        _allowances[msg.sender][spender] = amount;
        return true;
    }

    /// @dev 恒定 false，且不做任何状态变更
    function transfer(address, uint256) external pure returns (bool) {
        return false;
    }

    /// @dev 恒定 false，且不做任何状态变更
    function transferFrom(address, address, uint256) external pure returns (bool) {
        return false;
    }

    function mint(address account, uint256 amount) external {
        _balances[account] += amount;
        _totalSupply += amount;
    }
}

/// @title FeeOnTransferERC20 — 转账扣手续费的代币
/// @notice 用于证伪"入账金额 == 请求金额"这一假设。若合约按 `amount` 记账却只收到
///         `amount - fee`，抵押缺口会随每笔入金累积。
contract FeeOnTransferERC20 is IERC20 {
    uint256 public immutable feeBps;
    uint256 private _totalSupply;
    mapping(address account => uint256 balance) private _balances;
    mapping(address owner => mapping(address spender => uint256 amount)) private _allowances;

    constructor(uint256 feeBps_) {
        require(feeBps_ <= 10_000, "fee too high");
        feeBps = feeBps_;
    }

    function totalSupply() external view returns (uint256) {
        return _totalSupply;
    }

    function balanceOf(address account) external view returns (uint256) {
        return _balances[account];
    }

    function allowance(address owner, address spender) external view returns (uint256) {
        return _allowances[owner][spender];
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        _allowances[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        _move(msg.sender, to, amount);
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = _allowances[from][msg.sender];
        require(allowed >= amount, "allowance");
        if (allowed != type(uint256).max) _allowances[from][msg.sender] = allowed - amount;
        _move(from, to, amount);
        return true;
    }

    function mint(address account, uint256 amount) external {
        _balances[account] += amount;
        _totalSupply += amount;
    }

    function _move(address from, address to, uint256 amount) private {
        require(_balances[from] >= amount, "balance");
        uint256 fee = (amount * feeBps) / 10_000;
        _balances[from] -= amount;
        _balances[to] += amount - fee;
        _totalSupply -= fee;
    }
}
