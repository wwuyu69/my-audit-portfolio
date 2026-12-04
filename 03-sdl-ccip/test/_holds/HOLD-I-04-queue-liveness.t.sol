// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src/LaneVault4626.sol";
import { LaneQueueManager } from "../../src/LaneQueueManager.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-04 — 队列的 FIFO 结构与活性
/// @notice 断言两条性质：
///         (a) 结构：requestId 连续、无空洞、按序出队、清空后 head/tail 复位 —— 对照用，预期 GREEN
///         (b) 活性：只要队列中存在**可被支付**的请求，`processRedeemQueue` 必须至少推进一笔
///             —— 靶点，现状预期 **RED**
///
/// @dev (b) 是严格 FIFO 与"头部全有全无"判定的直接冲突：头部不可支付即整批 break，
///      尾部可支付请求被饿死。RED 即"活性不成立"的证据。
contract HOLD_I_04_QueueLiveness is Test {
  LaneVault4626 internal vault;
  LaneQueueManager internal queue;
  MockERC20 internal asset;

  address internal constant LP_A = address(0xA11CE);
  address internal constant LP_B = address(0xB0B);
  address internal constant LP_C = address(0xCA401);

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    queue = vault.queueManager();
    vault.setPauseFlags(false, false, false);

    _fund(LP_A);
    _fund(LP_B);
    _fund(LP_C);
  }

  function _fund(address lp) internal {
    asset.mint(lp, 200_000e18);
    vm.prank(lp);
    asset.approve(address(vault), type(uint256).max);
  }

  function _deposit(address lp, uint256 amount) internal {
    vm.prank(lp);
    vault.deposit(amount, lp);
  }

  function _enqueueAll(address lp) internal returns (uint256 requestId) {
    uint256 shares = vault.balanceOf(lp);
    vm.prank(lp);
    requestId = vault.requestRedeem(shares, lp, lp);
  }

  /* ------------------------------------------------------------------ */
  /* (a) 对照组：FIFO 结构 + 全额流动性下的完整排空                      */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_fifoStructureAndFullDrain() public {
    _deposit(LP_A, 10_000e18);
    _deposit(LP_B, 10_000e18);
    _deposit(LP_C, 10_000e18);

    uint256 idA = _enqueueAll(LP_A);
    uint256 idB = _enqueueAll(LP_B);
    uint256 idC = _enqueueAll(LP_C);

    assertEq(idA, 1, "ids are contiguous (no gaps)");
    assertEq(idB, 2, "ids are contiguous (no gaps)");
    assertEq(idC, 3, "ids are contiguous (no gaps)");
    assertEq(queue.headRequestId(), 1, "head at first request");
    assertEq(queue.tailRequestId(), 3, "tail at last request");
    assertEq(queue.pendingCount(), 3, "three pending");

    // 记录付款前的资产余额（LP 账上另有未入金的测试余量，故用增量而非绝对值）
    uint256 balABefore = asset.balanceOf(LP_A);
    uint256 balBBefore = asset.balanceOf(LP_B);
    uint256 balCBefore = asset.balanceOf(LP_C);

    uint256 processed = vault.processRedeemQueue(10);
    assertEq(processed, 3, "full liquidity drains the whole queue");
    assertEq(queue.pendingCount(), 0, "queue emptied");
    assertEq(queue.headRequestId(), 0, "head reset");
    assertEq(queue.tailRequestId(), 0, "tail reset");

    assertApproxEqRel(asset.balanceOf(LP_A) - balABefore, 10_000e18, 1e15, "A paid ~1:1");
    assertApproxEqRel(asset.balanceOf(LP_B) - balBBefore, 10_000e18, 1e15, "B paid ~1:1");
    assertApproxEqRel(asset.balanceOf(LP_C) - balCBefore, 10_000e18, 1e15, "C paid ~1:1");
  }

  /* ------------------------------------------------------------------ */
  /* (b) 靶点：部分流动性下的活性                                        */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I04_partialLiquidityMustProgress() public {
    // 头部 150k、尾部 50k，OPS 预留 60% → free 80k
    _deposit(LP_A, 150_000e18);
    _deposit(LP_B, 50_000e18);
    vault.reserveLiquidity(keccak256("I04-route"), 120_000e18, uint64(block.timestamp + 30 days));

    uint256 headId = _enqueueAll(LP_A);
    uint256 tailId = _enqueueAll(LP_B);

    uint256 idle = vault.availableFreeLiquidityForLP();
    uint256 tailDue = vault.previewRedeem(queue.getRequest(tailId).shares);
    uint256 headDue = vault.previewRedeem(queue.getRequest(headId).shares);

    emit log_named_uint("available", idle);
    emit log_named_uint("headDue  ", headDue);
    emit log_named_uint("tailDue  ", tailDue);

    // 前提：尾部请求确实在可提额度之内（否则"应推进"的前提不成立）
    assertLe(tailDue, idle, "precondition: tail request is affordable");

    uint256 processed = vault.processRedeemQueue(10);

    // 性质断言：存在可支付请求时，必须至少推进一笔 —— 现状预期 RED
    assertGe(processed, 1, "I-04 liveness: queue must progress while any request is affordable");
  }
}
