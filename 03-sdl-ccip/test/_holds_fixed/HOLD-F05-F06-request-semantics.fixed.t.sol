// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { LaneQueueManager } from "../../src_fixed/LaneQueueManager.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD F-05 / F-06 — 赎回入队语义拆分与全额赎回舍入
/// @notice F-05 语义（拆分为三个入口）：
///          · `requestRedeem(shares, receiver, owner)`  兼容层，第三方发起时收款人必须==owner
///          · `requestRedeemTo(receiver, shares)`       本人入队 + 自选收款人
///          · `requestRedeemFor(owner, shares)`         代客入队，收款人恒为 owner
///         F-06：`maxRedeem` 改用向上取整，使"全部份额赎回"不再因 1 wei 级差 revert。
///
/// @dev 全部预期 GREEN（针对 `src_fixed/`）。
contract HOLD_F05_F06_RequestSemantics is Test {
  LaneVault4626 internal vault;
  LaneQueueManager internal queue;
  MockERC20 internal asset;

  address internal constant LP = address(0xB0B);
  address internal constant SPENDER = address(0x5EED);
  address internal constant PAYEE = address(0xCAFE);

  uint256 internal constant DEPOSIT = 100_000e18;

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    queue = vault.queueManager();
    vault.setPauseFlags(false, false, false);

    asset.mint(LP, DEPOSIT);
    vm.prank(LP);
    asset.approve(address(vault), type(uint256).max);
    vm.prank(LP);
    vault.deposit(DEPOSIT, LP);

    vm.prank(LP);
    vault.approve(SPENDER, type(uint256).max);
  }

  /* ------------------------------------------------------------------ */
  /* F-05-1 第三方不得改写收款人                                          */
  /* ------------------------------------------------------------------ */

  function test_FIXED_thirdPartyCannotRedirectReceiver() public {
    uint256 shares = vault.balanceOf(LP);

    vm.prank(SPENDER);
    vm.expectRevert(LaneVault4626.ReceiverMustBeOwner.selector);
    vault.requestRedeem(shares, SPENDER, LP);
  }

  /* ------------------------------------------------------------------ */
  /* F-05-2 代客入队：收款人恒为所有者                                    */
  /* ------------------------------------------------------------------ */

  function test_FIXED_requestRedeemForPinsReceiverToOwner() public {
    uint256 shares = vault.balanceOf(LP);

    vm.prank(SPENDER);
    uint256 id = vault.requestRedeemFor(LP, shares);

    (, , address receiver, , , , ) = _fields(id);
    assertEq(receiver, LP, "requestRedeemFor must pin receiver to the share owner");
    assertEq(vault.balanceOf(LP), 0, "shares escrowed");
    assertGt(queue.pendingCount(), 0, "queued");
  }

  /* ------------------------------------------------------------------ */
  /* F-05-3 本人可自选收款人                                              */
  /* ------------------------------------------------------------------ */

  function test_FIXED_ownerMayChooseReceiverViaRequestRedeemTo() public {
    uint256 shares = vault.balanceOf(LP);

    vm.prank(LP);
    uint256 id = vault.requestRedeemTo(PAYEE, shares);

    (, , address receiver, , , , ) = _fields(id);
    assertEq(receiver, PAYEE, "owner may direct proceeds anywhere");

    // 付款后资金确实到 PAYEE
    vault.processRedeemQueue(10);
    assertApproxEqRel(asset.balanceOf(PAYEE), DEPOSIT, 2e16, "payee received the proceeds");
    assertEq(asset.balanceOf(LP), 0, "owner received nothing");
  }

  /* ------------------------------------------------------------------ */
  /* F-05-4 兼容层在 owner 本人发起时仍允许指定收款人                     */
  /* ------------------------------------------------------------------ */

  function test_FIXED_legacyPathStillAllowsOwnerChoice() public {
    uint256 shares = vault.balanceOf(LP);

    vm.prank(LP);
    uint256 id = vault.requestRedeem(shares, PAYEE, LP);

    (, , address receiver, , , , ) = _fields(id);
    assertEq(receiver, PAYEE, "legacy signature keeps working for the owner");
  }

  /* ------------------------------------------------------------------ */
  /* F-06 全额赎回不再因舍入 revert                                       */
  /* ------------------------------------------------------------------ */

  function test_FIXED_fullShareRedeemSucceeds() public {
    uint256 shares = vault.balanceOf(LP);
    assertEq(vault.maxRedeem(LP), shares, "maxRedeem covers the entire balance when liquid");

    uint256 balBefore = asset.balanceOf(LP);
    vm.prank(LP);
    vault.redeem(shares, LP, LP);
    uint256 received = asset.balanceOf(LP) - balBefore;

    assertApproxEqRel(received, DEPOSIT, 2e16, "full principal returned");
    assertEq(vault.balanceOf(LP), 0, "shares burned to zero");
  }

  /* ------------------------------------------------------------------ */
  /* F-06 对照：流动性不足时仍按 maxRedeem 截断                           */
  /* ------------------------------------------------------------------ */

  function test_FIXED_maxRedeemStillCappedByLiquidity() public {
    // 抽走 60%（利用率上限）流动性到 reserved
    vault.reserveLiquidity(keccak256("F05-route"), 60_000e18, uint64(block.timestamp + 1 days));

    uint256 cap = vault.maxRedeem(LP);
    assertLt(cap, vault.balanceOf(LP), "capped by available liquidity");
    assertGt(cap, 0, "still partially redeemable");
  }

  /// @dev RedeemRequest 字段顺序：requestId, owner, receiver, shares, enqueuedAt, deadline, status
  function _fields(uint256 id)
    internal
    view
    returns (uint256, address, address, uint256, uint64, uint64, LaneQueueManager.RequestStatus)
  {
    LaneQueueManager.RedeemRequest memory r = queue.getRequest(id);
    return (r.requestId, r.owner, r.receiver, r.shares, r.enqueuedAt, r.deadline, r.status);
  }
}
