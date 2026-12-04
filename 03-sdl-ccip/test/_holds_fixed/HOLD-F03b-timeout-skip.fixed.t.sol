// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { LaneQueueManager } from "../../src_fixed/LaneQueueManager.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD F-03b — 队列优先级的有界性与留痕
/// @notice 四条性质（全部预期 GREEN，针对 `src_fixed/`）：
///        (1) 未过 deadline：严格 FIFO 仍然成立（不做提前跳队）
///        (2) 过 deadline 且不可支付：头部请求必须被放弃优先级，尾部的可支付请求得以推进
///        (3) 放弃优先级的请求不会被饿死：流动性回来后必须能被支付
///        (4) deadline 在入队时固化：治理改参不得追溯影响已在队请求
contract HOLD_F03b_TimeoutSkip is Test {
  LaneVault4626 internal vault;
  LaneQueueManager internal queue;
  MockERC20 internal asset;

  address internal constant HEAD_LP = address(0xA11CE);
  address internal constant TAIL_LP = address(0xB0B);

  uint256 internal constant HEAD_DEP = 150_000e18;
  uint256 internal constant TAIL_DEP = 50_000e18;
  uint256 internal constant RESERVE_AMT = 120_000e18; // 60% 利用率上限
  uint64 internal constant TIMEOUT = 7 days;

  bytes32 internal constant ROUTE = keccak256("F03b-route");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    queue = vault.queueManager();

    vault.setPauseFlags(false, false, false);

    asset.mint(HEAD_LP, HEAD_DEP);
    asset.mint(TAIL_LP, TAIL_DEP);
    vm.prank(HEAD_LP);
    asset.approve(address(vault), type(uint256).max);
    vm.prank(TAIL_LP);
    asset.approve(address(vault), type(uint256).max);

    vm.prank(HEAD_LP);
    vault.deposit(HEAD_DEP, HEAD_LP);
    vm.prank(TAIL_LP);
    vault.deposit(TAIL_DEP, TAIL_LP);

    // OPS 把 60% 锁进 reserved → available 只剩 80k
    vault.reserveLiquidity(ROUTE, RESERVE_AMT, uint64(block.timestamp + 365 days));
  }

  function _enqueueAll(address lp) internal returns (uint256 id) {
    uint256 shares = vault.balanceOf(lp);
    vm.prank(lp);
    id = vault.requestRedeem(shares, lp, lp);
  }

  /* ------------------------------------------------------------------ */
  /* (1) 未过期：不得提前跳队                                            */
  /* ------------------------------------------------------------------ */

  function test_FIXED_beforeDeadline_strictFifoPreserved() public {
    uint256 headId = _enqueueAll(HEAD_LP);
    _enqueueAll(TAIL_LP);

    vm.warp(block.timestamp + 6 days); // < 7 天

    uint256 processed = vault.processRedeemQueue(10);
    assertEq(processed, 0, "no skipping before the deadline");
    assertEq(queue.pendingCount(), 2, "both requests still queued");
    assertEq(uint256(queue.getRequest(headId).status), uint256(LaneQueueManager.RequestStatus.Pending), "head still Pending");
  }

  /* ------------------------------------------------------------------ */
  /* (2) 过期且不可支付：放弃优先级，尾部得以推进                        */
  /* ------------------------------------------------------------------ */

  function test_FIXED_afterDeadline_headForfeitedAndTailPaid() public {
    uint256 headId = _enqueueAll(HEAD_LP);
    uint256 tailId = _enqueueAll(TAIL_LP);

    vm.warp(block.timestamp + TIMEOUT + 1 days);

    uint256 processed = vault.processRedeemQueue(10);
    assertEq(processed, 1, "tail request paid once the head forfeits priority");
    assertEq(queue.pendingCount(), 1, "only the forfeited head remains");

    assertEq(
      uint256(queue.getRequest(headId).status),
      uint256(LaneQueueManager.RequestStatus.Forfeited),
      "head marked as Forfeited (explicit accounting)"
    );
    assertEq(
      uint256(queue.getRequest(tailId).status), uint256(LaneQueueManager.RequestStatus.None), "tail settled and removed"
    );
  }

  /* ------------------------------------------------------------------ */
  /* (3) 放弃者不被饿死：流动性回来后必须能拿到钱                        */
  /* ------------------------------------------------------------------ */

  function test_FIXED_forfeitedRequestPaidWhenLiquidityReturns() public {
    _enqueueAll(HEAD_LP);
    _enqueueAll(TAIL_LP);

    vm.warp(block.timestamp + TIMEOUT + 1 days);
    vault.processRedeemQueue(10); // 尾部先走

    // 运营者释放预留，流动性回来
    vault.releaseReservation(ROUTE);
    assertGe(vault.availableFreeLiquidityForLP(), 150_000e18, "liquidity restored");

    uint256 processed = vault.processRedeemQueue(10);
    assertEq(processed, 1, "second pass pays the forfeited request");
    assertEq(queue.pendingCount(), 0, "queue fully drained");
  }

  /* ------------------------------------------------------------------ */
  /* (4) deadline 固化：治理改参不得追溯                                 */
  /* ------------------------------------------------------------------ */

  function test_FIXED_deadlineIsFixedAtEnqueue() public {
    uint256 headId = _enqueueAll(HEAD_LP);
    uint64 deadlineBefore = queue.getRequest(headId).deadline;
    assertEq(deadlineBefore, uint64(block.timestamp) + TIMEOUT, "deadline pinned at enqueue");

    vault.setQueueTimeout(1 days); // 治理下调

    vm.warp(block.timestamp + 2 days); // 超过新值，但未过原 deadline

    uint256 processed = vault.processRedeemQueue(10);
    assertEq(processed, 0, "existing request keeps its original deadline");
    assertEq(
      uint256(queue.getRequest(headId).status), uint256(LaneQueueManager.RequestStatus.Pending), "still Pending"
    );
  }
}
