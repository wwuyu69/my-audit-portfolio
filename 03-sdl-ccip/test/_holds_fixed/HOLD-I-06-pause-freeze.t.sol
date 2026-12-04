// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-06 — 全局暂停必须是"状态冻结"，而不只是"入口拦截"
/// @notice 性质：
///        (a) `globalPaused == true` 时，所有 LP 面与运营面的入口都应被拒绝 —— 对照，预期 GREEN
///        (b) `globalPaused == true` 时，**任何**会改变路由/在途状态或其桶归属的调用都应被拒绝
///            —— 靶点，预期 **RED**（`expireReservation` 例外）
///        (c) `reservePaused == true` 只应阻止"新增"预留，不应阻止运营者解除既有预留
///            —— 靶点，预期 **RED**（`releaseReservation` 同样被 `ReservePaused` 拦住）
contract HOLD_I_06_PauseFreeze is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant LP = address(0xB0B);
  address internal constant STRANGER = address(0xBAD);

  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant AMOUNT = 60_000e18;

  bytes32 internal constant ROUTE = keccak256("I06-route");
  bytes32 internal constant FILL = keccak256("I06-fill");
  bytes32 internal constant ROUTE2 = keccak256("I06-route-2");
  bytes32 internal constant FILL2 = keccak256("I06-fill-2");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    vault.setPauseFlags(false, false, false);

    asset.mint(LP, DEPOSIT);
    vm.prank(LP);
    asset.approve(address(vault), type(uint256).max);
    vm.prank(LP);
    vault.deposit(DEPOSIT, LP);
  }

  /* ------------------------------------------------------------------ */
  /* (a) 对照：暂停确实拦住了所有"正常"入口（预期 GREEN）                */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_pauseBlocksLpAndOperatorPaths() public {
    vault.reserveLiquidity(ROUTE, AMOUNT, uint64(block.timestamp + 1 days));
    vault.executeFill(ROUTE, FILL, AMOUNT);
    vault.setPauseFlags(true, true, true);

    vm.prank(LP);
    vm.expectRevert();
    vault.deposit(1e18, LP);

    vm.prank(LP);
    vm.expectRevert();
    vault.withdraw(1e18, LP, LP);

    vm.prank(LP);
    vm.expectRevert();
    vault.requestRedeem(1e18, LP, LP);

    vm.expectRevert();
    vault.reserveLiquidity(ROUTE2, 1e18, uint64(block.timestamp + 1 days));

    vm.expectRevert();
    vault.releaseReservation(ROUTE);

    vm.expectRevert();
    vault.executeFill(ROUTE2, FILL2, 1e18);

    vm.expectRevert();
    vault.processRedeemQueue(1);

    vm.expectRevert();
    vault.claimProtocolFees(address(this), 1);
  }

  /* ------------------------------------------------------------------ */
  /* (b) 靶点：暂停期间不得有任何状态流转（预期 RED）                    */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I06_pauseMustFreezeAllStateTransitions() public {
    vault.reserveLiquidity(ROUTE, AMOUNT, uint64(block.timestamp + 1 days));
    uint256 reservedBefore = vault.reservedLiquidityAssets();

    vault.setPauseFlags(true, true, true);
    vm.warp(block.timestamp + 2 days);

    // 性质断言：暂停期间不得改变预留状态 —— 现状预期 RED
    vm.prank(STRANGER);
    vm.expectRevert(); // 期望被拒绝；实际会成功 → 测试 RED
    vault.expireReservation(ROUTE);

    // 以下行仅为在失败时给出可读差值（不改变断言语义）
    assertEq(vault.reservedLiquidityAssets(), reservedBefore, "I-06b: reserved bucket must not move during a global pause");
  }

  /* ------------------------------------------------------------------ */
  /* (c) 靶点：reservePaused 不应阻止运营者解除既有预留（预期 RED）     */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I06_reservePausedMustNotBlockOperatorRelease() public {
    vault.reserveLiquidity(ROUTE2, AMOUNT, uint64(block.timestamp + 1 days));
    vault.setPauseFlags(false, false, true); // 仅停"新预留"

    // 性质断言：撤回既有预留应当被允许 —— 现状预期 RED（被 ReservePaused 拦下）
    vault.releaseReservation(ROUTE2);

    assertEq(vault.reservedLiquidityAssets(), 0, "I-06c: operator must be able to unwind its own reservation");
  }
}
