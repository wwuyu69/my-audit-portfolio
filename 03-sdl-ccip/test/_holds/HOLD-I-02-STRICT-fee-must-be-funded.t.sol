// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-02 (STRICT) — 每笔结算入账必须由本次真实到账支撑
/// @notice 强化版性质（比 `HOLD-I-02` 的余额等式更严）：
///         `reconcileSettlementSuccess` 计入的净费收入，必须 ≤ 本次调用实际流入金库的代币增量。
///         换言之：**历史的、非本次结算产生的余额，不得被当作本次费用入账**。
///
/// @dev 用例：
///        (a) 对照：无盈余时，未到账费用被 `BalanceDeficit` 拒绝 —— 预期 GREEN
///        (b) 靶点：先写损制造盈余，再声明等额费用 —— 预期 **RED**（Δacct = fee，Δbalance = 0）
///        (c) 靶点：直接捐赠制造的盈余同样可被当作费用 —— 预期 **RED**
///
///      (b) 与 (c) 合起来说明：`BalanceDeficit` 只校验"总余额够不够"，不区分"这笔钱是不是这次的"。
contract HOLD_I_02_STRICT_FeeMustBeFunded is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant WRITE_OFF = 60_000e18;
  uint256 internal constant DONATION = 10_000e18;

  bytes32 internal constant R_LOSS = keccak256("STRICT-route-loss");
  bytes32 internal constant F_LOSS = keccak256("STRICT-fill-loss");
  bytes32 internal constant R_FEE = keccak256("STRICT-route-fee");
  bytes32 internal constant F_FEE = keccak256("STRICT-fill-fee");
  bytes32 internal constant R_DON = keccak256("STRICT-route-donation");
  bytes32 internal constant F_DON = keccak256("STRICT-fill-donation");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));

    asset.mint(address(this), DEPOSIT);
    asset.approve(address(vault), type(uint256).max);

    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);
    vault.deposit(DEPOSIT, address(this));
  }

  function _acct() internal view returns (uint256) {
    return vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();
  }

  function _openFill(bytes32 routeId, bytes32 fillId, uint256 amount) internal {
    vault.reserveLiquidity(routeId, amount, uint64(block.timestamp + 1 days));
    vault.executeFill(routeId, fillId, amount);
  }

  /// @dev 断言"费用必须由本次流入支撑"：返回 Δacct 与 Δbalance 供断言
  function _settleAndMeasure(bytes32 fillId, uint256 principal, uint256 fee)
    internal
    returns (uint256 deltaAcct, uint256 deltaBal)
  {
    uint256 balBefore = asset.balanceOf(address(vault));
    uint256 acctBefore = _acct();

    vm.prank(ADAPTER);
    vault.reconcileSettlementSuccess(fillId, principal, fee);

    deltaAcct = _acct() - acctBefore;
    deltaBal = asset.balanceOf(address(vault)) - balBefore;
  }

  /* ------------------------------------------------------------------ */
  /* (a) 对照：无盈余 → 未到账费用被拒绝（预期 GREEN）                    */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_noSurplus_unfundedFeeIsRejected() public {
    _openFill(R_FEE, F_FEE, 60_000e18);

    vm.prank(ADAPTER);
    vm.expectRevert(); // BalanceDeficit(expected, actual)
    vault.reconcileSettlementSuccess(F_FEE, 60_000e18, 1e18);
  }

  /* ------------------------------------------------------------------ */
  /* (b) 靶点：写损制造的盈余可替代真实费用（预期 RED）                  */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I02_STRICT_writeOffSurplusMustNotPayFee() public {
    // 写损 60k，代币不出库 → 制造 60k 盈余
    _openFill(R_LOSS, F_LOSS, WRITE_OFF);
    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(F_LOSS, WRITE_OFF, 0);

    // 再开一笔，并声明一笔等于盈余的费用（无任何新代币流入）
    _openFill(R_FEE, F_FEE, 24_000e18);

    (uint256 deltaAcct, uint256 deltaBal) = _settleAndMeasure(F_FEE, 24_000e18, WRITE_OFF);

    emit log_named_uint("delta accounted ", deltaAcct);
    emit log_named_uint("delta balance   ", deltaBal);

    // 性质断言：入账金额不得超过本次真实流入 —— 现状预期 RED
    assertLe(deltaAcct, deltaBal, "I-02 strict: credited fee must be funded by this call's inflow");
  }

  /* ------------------------------------------------------------------ */
  /* (c) 靶点：捐赠盈余同样可替代真实费用（预期 RED）                    */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I02_STRICT_donationSurplusMustNotPayFee() public {
    // 第三方直接转账（不经过任何记账）
    asset.mint(address(vault), DONATION);

    _openFill(R_DON, F_DON, 60_000e18);

    (uint256 deltaAcct, uint256 deltaBal) = _settleAndMeasure(F_DON, 60_000e18, DONATION);

    emit log_named_uint("delta accounted ", deltaAcct);
    emit log_named_uint("delta balance   ", deltaBal);

    // 性质断言：捐赠不是结算收入，不得被计入本次费用 —— 现状预期 RED
    assertLe(deltaAcct, deltaBal, "I-02 strict: donation must not be credited as settlement income");
  }
}
