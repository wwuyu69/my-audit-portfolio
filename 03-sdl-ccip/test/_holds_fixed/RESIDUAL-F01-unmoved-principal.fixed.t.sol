// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title RESIDUAL F-01 — 修复后仍然存在的残余（架构性，非本次可修）
/// @notice 本文件**不是** HOLD 性质断言，而是"残余风险说明书"：用可执行代码钉住
///         "F-01 的缓解并未消除 surplus 本身"这一事实，避免报告夸大为"根因已修复"。
///
/// @dev 架构事实：`executeFill` 是纯记账，代币从不离开金库。
///      因此任何 `reconcileSettlementLoss(recovered < principal)` 都会让
///      `balanceOf(vault) > Σbuckets`（盈余），这是设计本身的产物，不是补丁能消除的。
///      本补丁只保证：这份盈余**不能再被认领为费用或回收款**。
contract RESIDUAL_F01_UnmovedPrincipal is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant PRINCIPAL = 60_000e18;

  bytes32 internal constant R_LOSS = keccak256("RES-loss-route");
  bytes32 internal constant F_LOSS = keccak256("RES-loss-fill");
  bytes32 internal constant R_FEE = keccak256("RES-fee-route");
  bytes32 internal constant F_FEE = keccak256("RES-fee-fill");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);

    asset.mint(address(this), DEPOSIT);
    asset.approve(address(vault), type(uint256).max);
    vault.deposit(DEPOSIT, address(this));
  }

  function _acct() internal view returns (uint256) {
    return vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();
  }

  /// @dev 全额写损（recovered = 0，合法）→ 盈余仍然产生，且等于本金
  function test_RESIDUAL_unfundedWriteOffStillLeavesSurplus() public {
    vault.reserveLiquidity(R_LOSS, PRINCIPAL, uint64(block.timestamp + 1 days));
    vault.executeFill(R_LOSS, F_LOSS, PRINCIPAL);

    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(F_LOSS, PRINCIPAL, 0);

    uint256 bal = asset.balanceOf(address(vault));
    uint256 acct = _acct();

    emit log_named_uint("balance ", bal);
    emit log_named_uint("accounted", acct);
    emit log_named_uint("surplus ", bal - acct);

    assertEq(bal - acct, PRINCIPAL, "RESIDUAL: unmoved principal leaves surplus (architectural)");
    assertLt(vault.totalAssets(), bal, "NAV written down while tokens stayed");
  }

  /// @dev 该盈余已不可被认领为费用（这是本次修复生效的部分）
  function test_RESIDUAL_surplusIsInertCannotBeCredited() public {
    vault.reserveLiquidity(R_LOSS, PRINCIPAL, uint64(block.timestamp + 1 days));
    vault.executeFill(R_LOSS, F_LOSS, PRINCIPAL);
    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(F_LOSS, PRINCIPAL, 0);

    // 写损后 NAV = 40k，利用率上限 60% ⇒ 本笔最多预留 24k
    vault.reserveLiquidity(R_FEE, 24_000e18, uint64(block.timestamp + 1 days));
    vault.executeFill(R_FEE, F_FEE, 24_000e18);

    vm.prank(ADAPTER);
    vm.expectRevert(); // 盈余不再能冒充费用
    vault.reconcileSettlementSuccess(F_FEE, 24_000e18, 24_000e18);
  }
}
