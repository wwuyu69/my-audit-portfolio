// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { LaneQueueManager } from "../../src_fixed/LaneQueueManager.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title POC TM-05 — 队列头阻塞（head-of-line blocking）
/// @notice 复现步骤（最小化）：
///           1. 两个 LP 入金 200k，OPS 按上限预留 60%（120k）→ `free` = 80k
///           2. 头位 LP 入队其全部份额（应付款 ≈150k > 可提 80k）
///           3. 尾部 LP 入队（应付款 ≈50k ≤ 可提 80k）**本可立即支付**
///           4. `processRedeemQueue(10)` → **processed = 0**：80k 流动性闲置，尾部请求被冻
///
/// @dev 现状预期全部 GREEN（攻击/故障成功复现）。修复后应转 RED。
///      本文件只复现"停止前进"这一现象，不主张已发生资金损失。
contract POC_TM_05_HeadOfLineBlocking is Test {
  LaneVault4626 internal vault;
  LaneQueueManager internal queue;
  MockERC20 internal asset;

  address internal constant HEAD_LP = address(0xA11CE); // 头位（ griefer / 大额 LP ）
  address internal constant TAIL_LP = address(0xB0B); // 尾部（被饿死的 LP ）

  uint256 internal constant HEAD_DEP = 150_000e18;
  uint256 internal constant TAIL_DEP = 50_000e18;
  uint256 internal constant RESERVE_AMT = 120_000e18; // 恰好 60% 利用率上限
  uint256 internal constant EXPIRY_WINDOW = 30 days;

  bytes32 internal constant ROUTE_ID = keccak256("TM05-route");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    queue = vault.queueManager();

    asset.mint(HEAD_LP, HEAD_DEP);
    asset.mint(TAIL_LP, TAIL_DEP);
    vm.prank(HEAD_LP);
    asset.approve(address(vault), type(uint256).max);
    vm.prank(TAIL_LP);
    asset.approve(address(vault), type(uint256).max);

    vault.setPauseFlags(false, false, false);
    vm.prank(HEAD_LP);
    vault.deposit(HEAD_DEP, HEAD_LP);
    vm.prank(TAIL_LP);
    vault.deposit(TAIL_DEP, TAIL_LP);

    // OPS 把 60% 锁进 reserved（利用率上限），free 只剩 80k
    vault.reserveLiquidity(ROUTE_ID, RESERVE_AMT, uint64(block.timestamp + EXPIRY_WINDOW));
  }

  /* ------------------------------------------------------------------ */
  /*                              helpers                               */
  /* ------------------------------------------------------------------ */

  function _enqueueAll(address lp) internal returns (uint256 requestId) {
    uint256 shares = vault.balanceOf(lp);
    vm.prank(lp);
    requestId = vault.requestRedeem(shares, lp, lp);
  }

  function _dueOf(uint256 requestId) internal view returns (uint256) {
    LaneQueueManager.RedeemRequest memory req = queue.getRequest(requestId);
    return vault.previewRedeem(req.shares);
  }

  /* ------------------------------------------------------------------ */
  /* 用例 1：头位阻塞 → 整批停摆（含本可支付的尾部请求）                 */
  /* ------------------------------------------------------------------ */

  function test_POC_TM05_headBlocksAffordableTailRequest() public {
    uint256 headId = _enqueueAll(HEAD_LP);
    uint256 tailId = _enqueueAll(TAIL_LP);
    assertEq(headId, 1, "head request id");
    assertEq(tailId, 2, "tail request id");

    uint256 idle = vault.availableFreeLiquidityForLP();
    uint256 tailDue = _dueOf(tailId);
    uint256 headDue = _dueOf(headId);

    emit log_named_uint("freeLiquidityAssets      ", vault.freeLiquidityAssets());
    emit log_named_uint("availableFreeLiquidityForLP", idle);
    emit log_named_uint("head payable             ", headDue);
    emit log_named_uint("tail payable             ", tailDue);

    // 事实：头部超出可提额度，尾部完全在额度之内
    assertGt(headDue, idle, "head request exceeds available liquidity");
    assertLe(tailDue, idle, "tail request is affordable *now*");

    uint256 processed = vault.processRedeemQueue(10);

    emit log_named_uint("processed                ", processed);
    emit log_named_uint("pendingCount             ", queue.pendingCount());

    assertEq(processed, 0, "head-of-line blocking: whole batch made no progress");
    assertEq(queue.pendingCount(), 2, "no request left the queue");
    assertEq(vault.availableFreeLiquidityForLP(), idle, "liquidity stayed idle, untouched");
  }

  /* ------------------------------------------------------------------ */
  /* 用例 2：入队即失去逃生口（份额托管 + 无取消函数）                   */
  /* ------------------------------------------------------------------ */

  function test_POC_TM05_lotsLackExitRoute() public {
    uint256 shares = vault.balanceOf(TAIL_LP);
    _enqueueAll(TAIL_LP);

    assertEq(vault.balanceOf(TAIL_LP), 0, "shares escrowed into the vault");
    assertEq(vault.maxWithdraw(TAIL_LP), 0, "maxWithdraw reports zero for queued LP");
    assertEq(vault.maxRedeem(TAIL_LP), 0, "maxRedeem reports zero for queued LP");

    // 队列没有 cancel / 无超时字段被使用：只能等 processRedeemQueue
    assertEq(vault.queueCancellationPolicy(), "no_cancel_once_enqueued", "queue policy: non-cancelable");

    // 直接赎回必然失败（份额已不在本人名下）
    vm.expectRevert();
    vm.prank(TAIL_LP);
    vault.redeem(shares, TAIL_LP, TAIL_LP);
  }

  /* ------------------------------------------------------------------ */
  /* 用例 3：时间不治愈 —— 反复处理 + 多个区块仍为 0                      */
  /* ------------------------------------------------------------------ */

  function test_POC_TM05_blockSurvivesRepeatedProcessing() public {
    _enqueueAll(HEAD_LP);
    _enqueueAll(TAIL_LP);

    // 预留仍在有效期内（30 天），模拟"运营未主动释放"的常态
    for (uint256 i = 0; i < 5; i++) {
      vm.warp(block.timestamp + 5 days);
      vm.roll(block.number + 100);

      uint256 processed = vault.processRedeemQueue(1_000); // 即便 OPS 拉满 maxRequests
      emit log_named_uint("iteration processed", processed);
      assertEq(processed, 0, "still no progress");
    }

    assertEq(queue.pendingCount(), 2, "queue unchanged after 25 days");
    assertEq(queue.headRequestId(), 1, "head never advanced");
  }

  /* ------------------------------------------------------------------ */
  /* 用例 4：预留期无上界 → 连唯一"无许可"的恢复通道也被关闭             */
  /* ------------------------------------------------------------------ */

  /// @dev `reserveLiquidity` 对 `expiry` 无任何上界校验，`expireReservation` 因此可被永久封死。
  ///      此时队列恢复只能依赖 OPS 主动 `releaseReservation` 或新入金（非无许可路径）。
  function test_POC_TM05_maxExpiryReservationForeclosesPermissionlessRecovery() public {
    MockERC20 a2 = new MockERC20("Mock LINK 2", "mLINK2");
    LaneVault4626 v2 = new LaneVault4626(IERC20(address(a2)), "Lane Vault LP 2", "lvLP2", 2 days, address(this));

    a2.mint(HEAD_LP, HEAD_DEP);
    a2.mint(TAIL_LP, TAIL_DEP);
    vm.prank(HEAD_LP);
    a2.approve(address(v2), type(uint256).max);
    vm.prank(TAIL_LP);
    a2.approve(address(v2), type(uint256).max);

    v2.setPauseFlags(false, false, false);
    vm.prank(HEAD_LP);
    v2.deposit(HEAD_DEP, HEAD_LP);
    vm.prank(TAIL_LP);
    v2.deposit(TAIL_DEP, TAIL_LP);

    bytes32 rid = keccak256("TM05-route-maxexpiry");
    v2.reserveLiquidity(rid, RESERVE_AMT, type(uint64).max); // 无上界校验

    // 注意：实参里的 `v2.balanceOf(...)` 会消耗掉 vm.prank，必须先取值再 prank
    uint256 headLot = v2.balanceOf(HEAD_LP);
    vm.prank(HEAD_LP);
    v2.requestRedeem(headLot, HEAD_LP, HEAD_LP);

    uint256 tailShares = v2.balanceOf(TAIL_LP);
    vm.prank(TAIL_LP);
    v2.requestRedeem(tailShares, TAIL_LP, TAIL_LP);
    // 十年后依旧如此
    vm.warp(block.timestamp + 3_650 days);

    assertEq(v2.processRedeemQueue(1_000), 0, "still no progress after a decade");
    assertEq(v2.queueManager().pendingCount(), 2, "queue still holds both requests");

    // 唯一无许可的恢复通道：过期释放 —— 永远不会到期
    vm.expectRevert();
    v2.expireReservation(rid);
  }
}
