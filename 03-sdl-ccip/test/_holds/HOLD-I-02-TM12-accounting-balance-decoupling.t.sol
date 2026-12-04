// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-02 / TM-12 — 会计桶合计必须等于金库实际持币
/// @notice 断言的性质（I-02）：
///         `asset.balanceOf(vault) == freeLiquidityAssets + reservedLiquidityAssets + inFlightLiquidityAssets`
///         badDebtReserve 与 protocolFee 是 `free` 内部的专项占用，不额外持有代币。
///
/// @dev 三个用例：
///        1. `test_CONTROL_successPathKeepsAccountingInSync`  —— 对照组，成功路径（费用真实到账）应为 GREEN，
///           用于证明本断言不是恒假、且 RED 只由亏损/紧急释放路径触发。
///        2. `test_HOLD_I02_lossPathKeepsAccountingInSync`     —— 现状预期 RED
///        3. `test_HOLD_I02_emergencyReleaseKeepsAccounting...` —— 现状预期 RED
///
///      触发方式完全相同：声明 `recovered`，但**不向金库转入任何代币**。
///      `reconcileSettlementSuccess` 有 `BalanceDeficit` 余额校验（src:491-494），
///      而 `reconcileSettlementLoss`（src:534）与 `emergencyReleaseFill`（src:584）没有。
///
/// @dev 观测方向说明（勿过度解读）：
///      RED 表现为 `balance > accounted`，即会计**低估**、真实盈余被困，而不是"凭空多出可提取资产"。
///      是否可被获利，另由 POC 轨道验证；本文件只证明 I-02 不成立。
contract HOLD_I_02_TM12_AccountingVsBalance is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant PRINCIPAL = 10_000e18;
  uint256 internal constant FEE = 500e18;
  uint256 internal constant EXPIRY_WINDOW = 1 hours;

  /// @dev 扮演 CCIP 适配器：`SETTLEMENT_ROLE` 在生产中只授予适配器合约，
  ///      金库的 admin 并不持有该角色（src:281-283）。此处显式分离，避免测试"越权成功"。
  address internal constant ADAPTER = address(0xA11CE5E7711E3);

  bytes32 internal constant ROUTE_OK = keccak256("TM12-route-control");
  bytes32 internal constant FILL_OK = keccak256("TM12-fill-control");
  bytes32 internal constant ROUTE_LOSS = keccak256("TM12-route-loss");
  bytes32 internal constant FILL_LOSS = keccak256("TM12-fill-loss");
  bytes32 internal constant ROUTE_EMRG = keccak256("TM12-route-emergency");
  bytes32 internal constant FILL_EMRG = keccak256("TM12-fill-emergency");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));

    asset.mint(address(this), DEPOSIT);
    asset.approve(address(vault), type(uint256).max);

    // 部署脚本默认三暂停；测试环境解除，使 OPS 路径可达。
    vault.setPauseFlags(false, false, false);
    vault.deposit(DEPOSIT, address(this));

    // 注册"适配器"，由它单独持有 SETTLEMENT_ROLE（生产：适配器合约）
    vault.setSettlementAdapter(ADAPTER);
  }

  /* ------------------------------------------------------------------ */
  /*                             helpers                                */
  /* ------------------------------------------------------------------ */

  /// @dev 会计口径合计（不含 badDebt/protocolFee 专项，它们是 free 的内部占用）
  function _accounted() internal view returns (uint256) {
    return vault.freeLiquidityAssets() + vault.reservedLiquidityAssets() + vault.inFlightLiquidityAssets();
  }

  /// @dev 预留 + 垫付：只动桶归属，不动代币 → 此后的 I-02 仍应为等式
  function _openFill(bytes32 routeId, bytes32 fillId) internal {
    vault.reserveLiquidity(routeId, PRINCIPAL, uint64(block.timestamp + EXPIRY_WINDOW));
    vault.executeFill(routeId, fillId, PRINCIPAL);
  }

  /* ------------------------------------------------------------------ */
  /* 对照组：成功路径（费用真实到账）→ 预期 GREEN                        */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_successPathKeepsAccountingInSync() public {
    _openFill(ROUTE_OK, FILL_OK);

    uint256 balBefore = asset.balanceOf(address(vault));
    uint256 acctBefore = _accounted();
    assertEq(balBefore, acctBefore, "precondition: accounting == balance");

    // 费用真实到账（success 路径要求的"新代币必须已转入"）
    asset.mint(address(vault), FEE);
    vm.prank(ADAPTER);
    vault.reconcileSettlementSuccess(FILL_OK, PRINCIPAL, FEE);

    emit log_named_uint("control.balance ", asset.balanceOf(address(vault)));
    emit log_named_uint("control.accounted", _accounted());

    assertEq(asset.balanceOf(address(vault)), _accounted(), "I-02: accounting == balance (success path)");
    assertEq(_accounted(), acctBefore + FEE, "success path: accounted grows by fee only");
  }

  /* ------------------------------------------------------------------ */
  /* 靶点 1：reconcileSettlementLoss —— 声明 recovered 但代币未到账      */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I02_lossPathKeepsAccountingInSync() public {
    _openFill(ROUTE_LOSS, FILL_LOSS);

    uint256 balBefore = asset.balanceOf(address(vault));
    uint256 acctBefore = _accounted();
    assertEq(balBefore, acctBefore, "precondition: accounting == balance");

    uint256 recovered = PRINCIPAL / 2;
    // 关键：不向金库转入任何代币，仅声明 recovered。
    vm.prank(ADAPTER);
    vault.reconcileSettlementLoss(FILL_LOSS, PRINCIPAL, recovered);

    uint256 balAfter = asset.balanceOf(address(vault));
    uint256 acctAfter = _accounted();

    emit log_named_uint("loss.balanceBefore ", balBefore);
    emit log_named_uint("loss.accountedBefore", acctBefore);
    emit log_named_uint("loss.balanceAfter  ", balAfter);
    emit log_named_uint("loss.accountedAfter ", acctAfter);

    // 以下两条为事实陈述
    assertEq(balAfter, balBefore, "tokens never moved: vault balance unchanged");
    assertEq(acctAfter, acctBefore - recovered, "accounting dropped by the unrecovered part");

    // 本轨道的性质断言：现状预期 RED
    assertEq(balAfter, acctAfter, "I-02: accounted buckets must equal vault balance after settlement loss");
  }

  /* ------------------------------------------------------------------ */
  /* 靶点 2：emergencyReleaseFill —— 同样声明 recovered 但代币未到账      */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I02_emergencyReleaseKeepsAccountingInSync() public {
    _openFill(ROUTE_EMRG, FILL_EMRG);

    uint256 balBefore = asset.balanceOf(address(vault));
    uint256 acctBefore = _accounted();
    assertEq(balBefore, acctBefore, "precondition: accounting == balance");

    // 越过 3 天紧急释放 timelock
    vm.warp(block.timestamp + vault.emergencyReleaseDelay() + 1);

    uint256 recovered = PRINCIPAL / 4;
    // 同样不向金库转入任何代币
    vault.emergencyReleaseFill(FILL_EMRG, recovered);

    uint256 balAfter = asset.balanceOf(address(vault));
    uint256 acctAfter = _accounted();

    emit log_named_uint("emergency.balanceBefore ", balBefore);
    emit log_named_uint("emergency.accountedBefore", acctBefore);
    emit log_named_uint("emergency.balanceAfter  ", balAfter);
    emit log_named_uint("emergency.accountedAfter ", acctAfter);

    assertEq(balAfter, balBefore, "tokens never moved: vault balance unchanged");

    // 本轨道的性质断言：现状预期 RED
    assertEq(balAfter, acctAfter, "I-02: accounted buckets must equal vault balance after emergency release");
  }
}
