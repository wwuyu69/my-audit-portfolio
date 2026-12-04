// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-08 — NAV 分解等式与坏账出表后的经济行为
/// @notice 五条性质（针对 `src_fixed/`，全部预期 GREEN）：
///        1. `totalAssets() == availableFreeLiquidityForLP() + reserved + inFlight`
///           —— 楔子只剩 `reserved + inFlight`，`badDebt` 造成的楔子归零
///        2. 费用入账后 NAV 增量 == `fee − badDebtCut − protocolFee`（坏账不再计入净值）
///        3. 亏损结算时坏账储备**真实冲抵** NAV 跌幅（此前只释放额度、不抵净值）
///        4. 两个专项之和永不超过 `free`（闭合 U-01 / TM-03c）
///        5. 健康金库不会被 insolvent 守卫误伤
contract HOLD_I_08_NavDecomposition is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  uint256 internal constant DEPOSIT = 100_000e18;

  bytes32 internal constant R1 = keccak256("I08-route-1");
  bytes32 internal constant F1 = keccak256("I08-fill-1");
  bytes32 internal constant R2 = keccak256("I08-route-2");
  bytes32 internal constant F2 = keccak256("I08-fill-2");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));
    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);

    asset.mint(address(this), DEPOSIT);
    asset.approve(address(vault), type(uint256).max);
    vault.deposit(DEPOSIT, address(this));
  }

  function _acct() internal view returns (uint256) {
    return vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();
  }

  function _wedge() internal view returns (uint256) {
    return vault.totalAssets() - vault.availableFreeLiquidityForLP();
  }

  /// @dev 正常结算：预留 → 垫付 → 费用真实到账 → 成功
  function _earnFees(bytes32 routeId, bytes32 fillId, uint256 principal, uint256 fee) internal {
    vault.reserveLiquidity(routeId, principal, uint64(block.timestamp + 1 days));
    vault.executeFill(routeId, fillId, principal);
    asset.mint(address(vault), fee);
    vm.prank(ADAPTER);
    vault.reconcileSettlementSuccess(fillId, principal, fee);
  }

  /* ------------------------------------------------------------------ */
  /* 1. NAV 分解等式：A == available + R + I                              */
  /* ------------------------------------------------------------------ */

  function test_FIXED_navEqualsAvailablePlusCommitted() public {
    _earnFees(R1, F1, 50_000e18, 50_000e18);

    uint256 a = vault.totalAssets();
    uint256 avail = vault.availableFreeLiquidityForLP();
    uint256 committed = vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();

    emit log_named_uint("totalAssets  ", a);
    emit log_named_uint("available    ", avail);
    emit log_named_uint("committed R+I", committed);
    emit log_named_uint("badDebt      ", vault.badDebtReserveAssets());

    assertEq(vault.badDebtReserveAssets(), 5_000e18, "10% of fee parked as buffer");
    assertEq(a, avail + committed, "I-08a: NAV == available + reserved + inFlight");
    assertEq(_wedge(), 0, "I-08a: bad debt no longer creates a wedge");
  }

  /* ------------------------------------------------------------------ */
  /* 2. 费用入账：NAV 增量 = fee − cut − protocolFee                      */
  /* ------------------------------------------------------------------ */

  function test_FIXED_feeAccrualExcludesBadDebtFromNav() public {
    vault.setPolicy(1000, 6000, 2000, 500, 1000); // protocolFeeBps = 5%

    uint256 navBefore = vault.totalAssets();
    uint256 fee = 50_000e18;
    _earnFees(R1, F1, 50_000e18, fee);

    uint256 cut = fee / 10;
    uint256 protocolFee = (fee * 500) / 10_000;
    uint256 expectedDelta = fee - cut - protocolFee;

    emit log_named_uint("NAV delta   ", vault.totalAssets() - navBefore);
    emit log_named_uint("expected    ", expectedDelta);

    assertEq(vault.totalAssets() - navBefore, expectedDelta, "I-08b: NAV grows by fee minus earmarks");
    assertEq(vault.badDebtReserveAssets(), cut, "buffer funded");
    assertEq(vault.protocolFeeAccruedAssets(), protocolFee, "protocol fee accrued");
  }

  /* ------------------------------------------------------------------ */
  /* 3. 亏损结算：坏账储备真实冲抵 NAV                                    */
  /* ------------------------------------------------------------------ */

  function test_FIXED_lossAbsorptionOffsetsNavDrop() public {
    // 先攒出坏账储备 5k
    _earnFees(R1, F1, 50_000e18, 50_000e18);
    assertEq(vault.badDebtReserveAssets(), 5_000e18, "buffer funded");

    uint256 navBefore = vault.totalAssets();

    // 再发生 60k 全损
    uint256 principal = 60_000e18;
    vault.reserveLiquidity(R2, principal, uint64(block.timestamp + 1 days));
    vault.executeFill(R2, F2, principal);
    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(F2, principal, 0);

    uint256 absorbed = 5_000e18; // min(buffer, loss)
    uint256 expectedDrop = principal - absorbed;

    emit log_named_uint("NAV before  ", navBefore);
    emit log_named_uint("NAV after   ", vault.totalAssets());

    assertEq(navBefore - vault.totalAssets(), expectedDrop, "I-08c: buffer offsets the NAV loss");
    assertEq(vault.badDebtReserveAssets(), 0, "buffer fully absorbed");
  }

  /* ------------------------------------------------------------------ */
  /* 4. 两个专项之和不超过 free（U-01 / TM-03c）                          */
  /* ------------------------------------------------------------------ */

  function test_FIXED_earmarksNeverExceedFree() public {
    vault.setPolicy(1000, 6000, 2000, 500, 1000);
    _earnFees(R1, F1, 50_000e18, 50_000e18); // B=5k, P=2.5k

    uint256 earmarks = vault.protocolFeeAccruedAssets() + vault.badDebtReserveAssets();
    emit log_named_uint("earmarks ", earmarks);
    emit log_named_uint("free     ", vault.freeLiquidityAssets());

    assertLe(earmarks, vault.freeLiquidityAssets(), "I-08d: P + B <= free is enforced");
  }

  /* ------------------------------------------------------------------ */
  /* 5. insolvent 守卫不误伤健康金库                                      */
  /* ------------------------------------------------------------------ */

  function test_FIXED_insolvencyGuardDoesNotBlockHealthyVault() public {
    assertGt(vault.totalAssets(), 0, "solvent");
    assertEq(vault.maxDeposit(address(this)), type(uint256).max, "deposits allowed");
    assertEq(vault.maxMint(address(this)), type(uint256).max, "mints allowed");

    // 真实入金仍然可用
    asset.mint(address(this), 1_000e18);
    uint256 shares = vault.deposit(1_000e18, address(this));
    assertGt(shares, 0, "deposit works");
  }
}
