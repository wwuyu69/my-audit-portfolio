// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { LaneQueueManager } from "../../src_fixed/LaneQueueManager.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title POC TM-03 — NAV 与可提额度的双口径楔子（wedge）
/// @notice 本条**不需要任何攻击者、不需要信任假设失效**：全程是正常跨链结算（真实费用到账）。
///
/// @dev 数学：
///        NAV       = free + reserved + inFlight − protocolFee          (src:164-170)
///        可提额度   = free − protocolFee − badDebtReserve               (src:200-206)
///        楔子 W     = NAV − 可提额度 = badDebtReserve + reserved + inFlight
///      在 reserved = inFlight = 0 的常态下，**W 恒等于 badDebtReserve**。
///
///        `badDebtReserve` 由结算费用的 `badDebtReserveCutBps`（默认 10%）持续注资，
///        **没有任何路径把它还给 LP**：它只在亏损结算时按 `badDebt -= absorb` 释放为可提额度
///        （而此时 NAV 已因亏损下降）。所以在无亏损的繁荣路径上，它是一份"计入 NAV、
///        却永远无法重见天日"的权益。
///
///      现状预期全部 GREEN（缺陷成立）。
contract POC_TM_03_DualMeasureWedge is Test {
  LaneVault4626 internal vault;
  LaneQueueManager internal queue;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  address internal constant LP1 = address(0x1111);
  address internal constant LP2 = address(0x2222);

  bytes32 internal constant ROUTE = keccak256("TM03-route");
  bytes32 internal constant FILL = keccak256("TM03-fill");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    queue = vault.queueManager();

    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);

    asset.mint(LP1, 500_000e18);
    asset.mint(LP2, 500_000e18);
    vm.prank(LP1);
    asset.approve(address(vault), type(uint256).max);
    vm.prank(LP2);
    asset.approve(address(vault), type(uint256).max);
  }

  /* ------------------------------------------------------------------ */
  /*                              helpers                               */
  /* ------------------------------------------------------------------ */

  function _deposit(address lp, uint256 amount) internal {
    vm.prank(lp);
    vault.deposit(amount, lp);
  }

  /// @dev 完全正常的结算：预留 → 垫付 → 费用**真实到账** → 成功结算
  function _earnFees(uint256 principal, uint256 fee) internal {
    vault.reserveLiquidity(ROUTE, principal, uint64(block.timestamp + 1 days));
    vault.executeFill(ROUTE, FILL, principal);
    asset.mint(address(vault), fee); // 费用真实流入
    vm.prank(ADAPTER);
    vault.reconcileSettlementSuccess(FILL, principal, fee);
  }

  /* ------------------------------------------------------------------ */
  /* 用例 1：楔子恒等于 badDebtReserve，且永不可兑现                      */
  /* ------------------------------------------------------------------ */

  function test_POC_TM03_wedgeEqualsBadDebtReserveAndIsUnreachable() public {
    _deposit(LP1, 100_000e18);
    _earnFees(50_000e18, 50_000e18); // 正常结算，费用真实到账

    uint256 nav = vault.totalAssets();
    uint256 avail = vault.availableFreeLiquidityForLP();
    uint256 wedge = nav - avail;

    emit log_named_uint("NAV                     ", nav);
    emit log_named_uint("availableFreeLiquidity  ", avail);
    emit log_named_uint("wedge (NAV - available) ", wedge);
    emit log_named_uint("badDebtReserveAssets    ", vault.badDebtReserveAssets());
    emit log_named_uint("protocolFeeAccruedAssets", vault.protocolFeeAccruedAssets());

    // 楔子恰等于坏账资金，与协议费无关（协议费默认 0：不构成"双扣"）
    assertEq(vault.protocolFeeAccruedAssets(), 0, "protocol fee is zero by default");
    assertEq(wedge, vault.badDebtReserveAssets(), "wedge == bad debt earmark exactly");
    assertEq(wedge, 5_000e18, "10% of the 50k fee income is walled off");

    // 把可提额度全部取走
    uint256 sharesBefore = vault.balanceOf(LP1);
    vm.prank(LP1);
    vault.withdraw(avail, LP1, LP1);

    uint256 residualNav = vault.previewRedeem(vault.balanceOf(LP1));
    emit log_named_uint("residual NAV            ", residualNav);
    emit log_named_uint("residual available      ", vault.availableFreeLiquidityForLP());
    emit log_named_uint("residual maxWithdraw    ", vault.maxWithdraw(LP1));

    assertGt(sharesBefore, 0, "still holds shares");
    assertEq(vault.availableFreeLiquidityForLP(), 0, "no withdrawable liquidity left");
    assertEq(vault.maxWithdraw(LP1), 0, "maxWithdraw is zero");
    assertApproxEqRel(residualNav, 5_000e18, 1e15, "yet NAV still claims ~5k of value");
  }

  /* ------------------------------------------------------------------ */
  /* 用例 2：先入场者按 NAV 全额退出，最后离场者独自承担整块楔子         */
  /* ------------------------------------------------------------------ */

  function test_POC_TM03_firstExitFullNavLastExitAbsorbsWedge() public {
    _deposit(LP1, 50_000e18);
    _deposit(LP2, 50_000e18);
    _earnFees(50_000e18, 50_000e18); // NAV 150k，其中 5k 是楔子

    uint256 lp1Nav = vault.previewRedeem(vault.balanceOf(LP1));
    uint256 lp2Nav = vault.previewRedeem(vault.balanceOf(LP2));
    emit log_named_uint("LP1 NAV quoted          ", lp1Nav);

    // LP1 先行全额退出（价格按 NAV，含楔子）；用 maxRedeem 规避全额赎回的舍入 revert
    uint256 lp1BalBefore = asset.balanceOf(LP1);
    uint256 lp1Redeemable = vault.maxRedeem(LP1);
    vm.prank(LP1);
    vault.redeem(lp1Redeemable, LP1, LP1);
    uint256 lp1Received = asset.balanceOf(LP1) - lp1BalBefore;

    uint256 lp2NavAfter = vault.previewRedeem(vault.balanceOf(LP2));
    uint256 lp2Withdrawable = vault.maxWithdraw(LP2);

    emit log_named_uint("LP1 received            ", lp1Received);
    emit log_named_uint("LP2 NAV before LP1 exit ", lp2Nav);
    emit log_named_uint("LP2 NAV after  LP1 exit ", lp2NavAfter);
    emit log_named_uint("LP2 withdrawable now    ", lp2Withdrawable);

    assertApproxEqRel(lp1Received, 75_000e18, 2e16, "first exit gets full NAV share");
    assertApproxEqRel(lp2NavAfter, 75_000e18, 2e16, "LP2 still owed 75k on paper");
    assertApproxEqRel(lp2Withdrawable, 70_000e18, 2e16, "but only 70k is withdrawable");
    assertLt(lp2Withdrawable, lp2NavAfter, "last exit eats the entire 5k wedge");
  }

  /* ------------------------------------------------------------------ */
  /* 用例 3：楔子永久卡死最后一笔赎回（与 TM-05 复合）                    */
  /* ------------------------------------------------------------------ */

  function test_POC_TM03_wedgePermanentlyBlocksLastRedemption() public {
    _deposit(LP1, 50_000e18);
    _deposit(LP2, 50_000e18);
    _earnFees(50_000e18, 50_000e18);

    uint256 lp1Redeemable = vault.maxRedeem(LP1);
    vm.prank(LP1);
    vault.redeem(lp1Redeemable, LP1, LP1);

    // LP2 只能入队，因为可提额度 < 其 NAV
    uint256 shares = vault.balanceOf(LP2);
    vm.prank(LP2);
    vault.requestRedeem(shares, LP2, LP2);

    // 之后没有任何外部动作：可提额度永远停在 70k，而队首应付款是 75k
    for (uint256 i = 0; i < 3; i++) {
      vm.warp(block.timestamp + 30 days);
      uint256 processed = vault.processRedeemQueue(100);
      emit log_named_uint("processed", processed);
      assertEq(processed, 0, "wedge permanently blocks the head request");
    }

    assertEq(queue.pendingCount(), 1, "request never leaves the queue");
  }
}
