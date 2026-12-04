// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title POC-00 — 轨道就绪自检（不是攻击面，不计入 TM 编号）
/// @notice 证明 `test/_poc_/` 轨道可独立跑通：依赖解析、Mock、金库部署、存取路径。
///         预期 GREEN。若本文件变红，说明是环境问题而非缺陷信号，不应写入任何 finding。
contract POC_00_HARNESS_Readiness is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    asset.mint(address(this), 10_000e18);
    asset.approve(address(vault), type(uint256).max);
    vault.setPauseFlags(false, false, false);
  }

  function test_HARNESS_depositAndAccountingInSync() public {
    uint256 shares = vault.deposit(1_000e18, address(this));

    assertGt(shares, 0, "shares minted");
    assertEq(vault.freeLiquidityAssets(), 1_000e18, "free bucket funded");
    assertEq(
      asset.balanceOf(address(vault)),
      vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets(),
      "I-02 holds on the untouched deposit path"
    );
  }
}
