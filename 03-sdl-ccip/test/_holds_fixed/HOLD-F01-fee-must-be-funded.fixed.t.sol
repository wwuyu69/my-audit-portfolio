// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD F-01 (fixed twin) — 历史盈余不得被当作本次结算收入
/// @notice 由 `HOLD-I-02-STRICT-fee-must-be-funded.t.sol` 翻译而来。
///         原断言（调用成功后再比 Δaccounted ≤ Δbalance）在 `src/` 上是 RED；
///         修复后同一场景**直接被拒绝**，故本文件断言 revert。
///
/// @dev 目标状态：全绿。
contract HOLD_F01_FeeMustBeFunded is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  uint256 internal constant DEPOSIT = 200_000e18;
  uint256 internal constant WRITE_OFF = 60_000e18;
  uint256 internal constant DONATION = 10_000e18;

  bytes32 internal constant R_LOSS = keccak256("F01S-loss-route");
  bytes32 internal constant F_LOSS = keccak256("F01S-loss-fill");
  bytes32 internal constant R_SUR = keccak256("F01S-sur-route");
  bytes32 internal constant F_SUR = keccak256("F01S-sur-fill");
  bytes32 internal constant R_DON = keccak256("F01S-don-route");
  bytes32 internal constant F_DON = keccak256("F01S-don-fill");
  bytes32 internal constant R_OK = keccak256("F01S-ok-route");
  bytes32 internal constant F_OK = keccak256("F01S-ok-fill");
  bytes32 internal constant R_CAP = keccak256("F01S-cap-route");
  bytes32 internal constant F_CAP = keccak256("F01S-cap-fill");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);

    asset.mint(address(this), DEPOSIT);
    asset.approve(address(vault), type(uint256).max);
    vault.deposit(DEPOSIT, address(this));
  }

  function _openFill(bytes32 routeId, bytes32 fillId, uint256 amount) internal {
    vault.reserveLiquidity(routeId, amount, uint64(block.timestamp + 1 days));
    vault.executeFill(routeId, fillId, amount);
  }

  /* ------------------------------------------------------------------ */
  /* 1. 写损制造的盈余不得用于"支付"本次费用                             */
  /* ------------------------------------------------------------------ */

  function test_FIXED_writeOffSurplusCannotPayFee() public {
    _openFill(R_LOSS, F_LOSS, WRITE_OFF);
    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(F_LOSS, WRITE_OFF, 0); // 制造 60k 盈余

    // 新开一笔垫付（快照已包含那 60k 盈余）
    _openFill(R_SUR, F_SUR, WRITE_OFF);

    // 声明费用 = 盈余（≤ principal，故绕过"费用不超本金"的新上限，专测盈余通道）
    vm.prank(ADAPTER);
    vm.expectRevert(); // BalanceDeficit(fee, newInflow = 0)
    vault.reconcileSettlementSuccess(F_SUR, WRITE_OFF, WRITE_OFF);
  }

  /* ------------------------------------------------------------------ */
  /* 2. 捐赠制造的盈余同样不得被当作结算收入                             */
  /* ------------------------------------------------------------------ */

  function test_FIXED_donationSurplusCannotPayFee() public {
    asset.mint(address(vault), DONATION); // 直接捐赠，不经过记账

    _openFill(R_DON, F_DON, WRITE_OFF); // 快照已包含捐赠

    vm.prank(ADAPTER);
    vm.expectRevert();
    vault.reconcileSettlementSuccess(F_DON, WRITE_OFF, DONATION);
  }

  /* ------------------------------------------------------------------ */
  /* 3. 费用不得超过本金（新增上限）                                     */
  /* ------------------------------------------------------------------ */

  function test_FIXED_feeCannotExceedPrincipal() public {
    _openFill(R_CAP, F_CAP, 20_000e18);
    asset.mint(address(vault), 60_000e18); // 即便真的到账，也不能报 3 倍本金

    vm.prank(ADAPTER);
    vm.expectRevert(); // InvalidAmount()
    vault.reconcileSettlementSuccess(F_CAP, 20_000e18, 60_000e18);
  }

  /* ------------------------------------------------------------------ */
  /* 4. 对照：真实到账的费用仍可正常入账                                 */
  /* ------------------------------------------------------------------ */

  function test_FIXED_fundedFeeStillWorks() public {
    _openFill(R_OK, F_OK, WRITE_OFF);

    uint256 fee = 5_000e18;
    asset.mint(address(vault), fee); // 垫付之后真实到账

    uint256 acctBefore = _acct();
    vm.prank(ADAPTER);
    vault.reconcileSettlementSuccess(F_OK, WRITE_OFF, fee);

    assertEq(_acct(), acctBefore + fee, "accounting grows by the funded fee only");
    assertEq(vault.badDebtReserveAssets(), fee / 10, "10% parked as bad debt reserve");
  }

  function _acct() internal view returns (uint256) {
    return vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();
  }
}
