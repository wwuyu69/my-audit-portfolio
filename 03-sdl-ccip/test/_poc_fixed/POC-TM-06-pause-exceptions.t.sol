// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title POC TM-06 — 暂停语义例外（pause ≠ freeze）
/// @notice `globalPaused` 的设计意图是"全局急停"，但它只拦截带 `_requireNotGlobalPaused()` 的入口。
///         `expireReservation`（无角色、无暂停检查，src:429-446）完全豁免，
///         `emergencyReleaseFill`（GOVERNANCE，src:562-593）同样豁免。
///
/// @dev 三个用例：
///        1. 全局暂停期间：OPS 既不能释放也不能垫付，**路人甲**却能把路由强制解除。
///        2. `reservePaused`（只想停"新预留"）把运营者的 `releaseReservation` 一并锁死，
///           而路人甲的过期解除照常可用 —— 权限顺序被倒置。
///        3. `emergencyReleaseFill` 在全局暂停期间照常写损，NAV 在"急停"中继续下跌。
///
///      现状预期全部 GREEN。
contract POC_TM_06_PauseExceptions is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  address internal constant LP = address(0xB0B);
  address internal constant STRANGER = address(0xBAD);

  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant AMOUNT = 60_000e18;

  bytes32 internal constant ROUTE_A = keccak256("TM06-route-a");
  bytes32 internal constant FILL_A = keccak256("TM06-fill-a");
  bytes32 internal constant ROUTE_B = keccak256("TM06-route-b");
  bytes32 internal constant FILL_B = keccak256("TM06-fill-b");
  bytes32 internal constant ROUTE_C = keccak256("TM06-route-c");
  bytes32 internal constant FILL_C = keccak256("TM06-fill-c");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));

    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);

    asset.mint(LP, DEPOSIT);
    vm.prank(LP);
    asset.approve(address(vault), type(uint256).max);
    vm.prank(LP);
    vault.deposit(DEPOSIT, LP);
  }

  function _status(bytes32 routeId) internal view returns (LaneVault4626.RouteStatus s) {
    (s,,,) = vault.routes(routeId);
  }

  /* ------------------------------------------------------------------ */
  /* 用例 1：全局暂停 ≠ 状态冻结 —— 路人甲可强制解除路由                 */
  /* ------------------------------------------------------------------ */

  function test_POC_TM06_strangerUnwindsRouteWhilePaused() public {
    vault.reserveLiquidity(ROUTE_A, AMOUNT, uint64(block.timestamp + 1 days));
    vault.setPauseFlags(true, true, true); // 全局急停
    vm.warp(block.timestamp + 2 days); // 预留过期

    // 运营者的两条路都被暂停拦住
    vm.expectRevert();
    vault.releaseReservation(ROUTE_A);
    vm.expectRevert();
    vault.executeFill(ROUTE_A, FILL_A, AMOUNT);

    emit log_named_uint("reserved before (paused)", vault.reservedLiquidityAssets());

    // 路人甲：无需角色、不查暂停，直接改状态
    vm.prank(STRANGER);
    vault.expireReservation(ROUTE_A);

    emit log_named_uint("reserved after  (paused)", vault.reservedLiquidityAssets());
    emit log_named_uint("free after      (paused)", vault.freeLiquidityAssets());

    assertEq(uint256(_status(ROUTE_A)), uint256(LaneVault4626.RouteStatus.Released), "route released while paused");
    assertEq(vault.reservedLiquidityAssets(), 0, "reserved bucket drained during a global pause");
    assertEq(vault.freeLiquidityAssets(), DEPOSIT, "liquidity moved back to free while paused");

    // 解除暂停后也无法挽回：路由已处于终态
    vault.setPauseFlags(false, false, false);
    vm.expectRevert();
    vault.executeFill(ROUTE_A, FILL_A, AMOUNT);
  }

  /* ------------------------------------------------------------------ */
  /* 用例 2：reservePaused 把运营者的"撤回"一并锁死（权限顺序倒置）      */
  /* ------------------------------------------------------------------ */

  function test_POC_TM06_reservePausedBlocksOperatorButNotStranger() public {
    vault.reserveLiquidity(ROUTE_B, AMOUNT, uint64(block.timestamp + 1 days));

    // 只暂停"新预留"这一档
    vault.setPauseFlags(false, false, true);

    // 运营者：既不能垫付（预期内），也不能撤回（预期外）
    vm.expectRevert();
    vault.executeFill(ROUTE_B, FILL_B, AMOUNT);
    vm.expectRevert();
    vault.releaseReservation(ROUTE_B);

    // 路人甲：过期后照常解除
    vm.warp(block.timestamp + 2 days);
    vm.prank(STRANGER);
    vault.expireReservation(ROUTE_B);

    assertEq(uint256(_status(ROUTE_B)), uint256(LaneVault4626.RouteStatus.Released), "stranger unwinds under reservePaused");
    assertEq(vault.reservedLiquidityAssets(), 0, "operator lost control of its own reservation");
  }

  /* ------------------------------------------------------------------ */
  /* 用例 3：emergencyReleaseFill 在全局暂停期间继续写损                 */
  /* ------------------------------------------------------------------ */

  function test_POC_TM06_emergencyReleaseWritesLossWhilePaused() public {
    vault.reserveLiquidity(ROUTE_C, AMOUNT, uint64(block.timestamp + 1 days));
    vault.executeFill(ROUTE_C, FILL_C, AMOUNT);

    uint256 navBeforePause = vault.totalAssets();
    vault.setPauseFlags(true, true, true);
    vm.warp(block.timestamp + 3 days + 1); // 越过 72h 紧急释放期

    // 暂停期间 LP 连赎回都被拦住
    vm.prank(LP);
    vm.expectRevert();
    vault.withdraw(1e18, LP, LP);

    // 但治理仍可写损，NAV 在"急停"中继续下跌
    vault.emergencyReleaseFill(FILL_C, 0);

    uint256 navAfter = vault.totalAssets();
    emit log_named_uint("NAV before pause", navBeforePause);
    emit log_named_uint("NAV after writeoff", navAfter);

    (LaneVault4626.FillStatus fs,,,) = vault.fills(FILL_C);
    assertEq(uint256(fs), uint256(LaneVault4626.FillStatus.SettledLoss), "fill written off during pause");
    assertEq(navAfter, navBeforePause - AMOUNT, "NAV drops by the full principal while paused");
  }
}
