// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";

/// @title L1VaultFixed — 修复版金库
/// @notice 相对基线 `L1Vault` 的三点变化：
///         1. 取消 `approveTo`：不再让 bridge 持有 `type(uint256).max` 额度（消除 I6 的全额敞口）；
///         2. 改为 `transferOut`，资金移动必须显式指定收款人与金额；
///         3. 使用 SafeERC20，避免把"未检查返回值"引入新的静默失败路径。
contract L1VaultFixed is Ownable {
    using SafeERC20 for IERC20;

    IERC20 public immutable token;

    error L1VaultFixed__ZeroAddress();

    event TransferOut(address indexed to, uint256 amount);

    constructor(IERC20 _token) Ownable(msg.sender) {
        if (address(_token) == address(0)) revert L1VaultFixed__ZeroAddress();
        token = _token;
    }

    /// @dev 仅 owner（即 bridge）可调用；没有"授权第三方"的能力
    function transferOut(address to, uint256 amount) external onlyOwner {
        token.safeTransfer(to, amount);
        emit TransferOut(to, amount);
    }
}
