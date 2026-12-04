// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD F-01 (fixed twin) — 回收款必须真实到账
/// @notice 由 `HOLD-I-02-TM12-accounting-balance-decoupling.t.sol` 翻译而来。
///         原断言在 `src/` 上是 RED（写损可凭空声明 recovered）；本文件断言修复后的
///         `src_fixed/` 行为：未到账的 recovered 必须被拒绝。
///
/// @dev 目标状态：全绿。
contract HOLD_F01_RecoveryMustBeFunded is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant PRINCIPAL = 60_000e18;

  bytes32 internal constant R_LOSS = keccak256("F01-loss-route");
  bytes32 internal constant F_LOSS = keccak256("F01-loss-fill");
  bytes32 internal constant R_OK = keccak256("F01-ok-route");
  bytes32 internal constant F_OK = keccak256("F01-ok-fill");
  bytes32 internal constant R_EMRG = keccak256("F01-emrg-route");
  bytes32 internal constant F_EMRG = keccak256("F01-emrg-fill");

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
  /* 1. 写损时声明 recovered 但代币未到账 → 必须拒绝                      */
  /* ------------------------------------------------------------------ */

  function test_FIXED_lossRecoveryMustBeFunded() public {
    _openFill(R_LOSS, F_LOSS, PRINCIPAL);

    vm.prank(ADAPTER);
    vm.expectRevert(); // BalanceDeficit(recovered, newInflow=0)
    vault.reconcileSettlementLoss(F_LOSS, PRINCIPAL, PRINCIPAL / 2);
  }

  /* ------------------------------------------------------------------ */
  /* 2. 紧急释放同样必须由真实到账支撑                                    */
  /* ------------------------------------------------------------------ */

  function test_FIXED_emergencyRecoveryMustBeFunded() public {
    _openFill(R_EMRG, F_EMRG, PRINCIPAL);
    vm.warp(block.timestamp + vault.emergencyReleaseDelay() + 1);

    vm.expectRevert();
    vault.emergencyReleaseFill(F_EMRG, PRINCIPAL / 4);
  }

  /* ------------------------------------------------------------------ */
  /* 3. 对照：真实到账的回收款仍可正常入账                                */
  /* ------------------------------------------------------------------ */

  function test_FIXED_fundedRecoveryStillWorks() public {
    _openFill(R_OK, F_OK, PRINCIPAL);

    uint256 recovered = PRINCIPAL / 2;
    asset.mint(address(vault), recovered); // 真实到账（发生在 executeFill 之后）

    uint256 acctBefore = _acct();
    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(F_OK, PRINCIPAL, recovered);

    (LaneVault4626.FillStatus st,,,) = vault.fills(F_OK);
    assertEq(uint256(st), uint256(LaneVault4626.FillStatus.SettledLoss), "settled as loss");
    assertEq(_acct(), acctBefore - PRINCIPAL + recovered, "accounting drops by the unrecovered part only");
  }

  function _acct() internal view returns (uint256) {
    return vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();
  }
}
