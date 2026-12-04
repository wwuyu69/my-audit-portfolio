// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src/LaneVault4626.sol";
import { LaneQueueManager } from "../../src/LaneQueueManager.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-07 — 第三方发起的赎回入队，收款人必须仍是份额所有者
/// @notice 性质：`requestRedeem` 由非 owner 发起时（仅凭 allowance），
///        `receiver` 不得被改写为发起者或其指定地址——否则"代客赎回"会退化为"代客收款"。
///
/// @dev (a) 对照：owner 自己发起的入队，收款人可为任意地址（正常能力）→ 预期 GREEN
///      (b) 靶点：非 owner 发起时，收款人仍被改写 → 预期 **RED**
contract HOLD_I_07_ForcedEnqueueReceiver is Test {
  LaneVault4626 internal vault;
  LaneQueueManager internal queue;
  MockERC20 internal asset;

  address internal constant SPENDER = address(0x5EED);
  address internal constant LP = address(0xB0B);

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

  function _receiverOf(uint256 id) internal view returns (address receiver) {
    // 返回元组为 (requestId, owner, receiver, shares, enqueuedAt) → receiver 在第 3 位
    (, , receiver, , ) = _req(id);
  }

  function _req(uint256 id)
    internal
    view
    returns (uint256 requestId, address owner, address receiver, uint256 shares, uint64 enqueuedAt)
  {
    LaneQueueManager.RedeemRequest memory r = queue.getRequest(id);
    return (r.requestId, r.owner, r.receiver, r.shares, r.enqueuedAt);
  }

  /* ------------------------------------------------------------------ */
  /* (a) 对照：owner 自己发起时，收款人可自选（预期 GREEN）              */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_ownerInitiatedEnqueueMayChooseReceiver() public {
    uint256 shares = vault.balanceOf(LP);
    vm.prank(LP);
    uint256 id = vault.requestRedeem(shares, address(0xCAFE), LP);

    assertEq(_receiverOf(id), address(0xCAFE), "owner may direct proceeds anywhere");
  }

  /* ------------------------------------------------------------------ */
  /* (b) 靶点：非 owner 发起时不得改写收款人（预期 RED）                 */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I07_thirdPartyMustNotRedirectReceiver() public {
    uint256 shares = vault.balanceOf(LP);

    vm.prank(SPENDER);
    uint256 id = vault.requestRedeem(shares, SPENDER, LP);

    emit log_named_address("receiver recorded", _receiverOf(id));

    // 性质断言：代客入队的收款人必须仍是份额所有者 —— 现状预期 RED
    assertEq(_receiverOf(id), LP, "I-07: a third party must not redirect redemption proceeds");
  }
}
