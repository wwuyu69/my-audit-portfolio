// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import { Test } from "forge-std/Test.sol";
import { IERC20 } from "openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";

import { LaneVault4626 } from "../../src_fixed/LaneVault4626.sol";
import { MockERC20 } from "../mocks/MockERC20.sol";

/// @title HOLD I-05 — 单位份额权益与可兑现性
/// @notice 三条性质：
///        (a) 协议费的累积与提取，不得改变单位份额的 NAV —— 对照，**预期 GREEN**
///            （若此条 GREEN，"协议费双扣"假设即被证伪）
///        (b) 协议费提取不得改变可提额度 —— 对照，**预期 GREEN**
///        (c) 在无预留、无在途、未暂停的常态下，LP 的全部份额权益应当可即时兑现
///            `maxWithdraw(owner) == previewRedeem(balanceOf(owner))` —— 靶点，**预期 RED**
contract HOLD_I_05_NavVersusWithdrawable is Test {
  LaneVault4626 internal vault;
  MockERC20 internal asset;

  address internal constant ADAPTER = address(0xADA97E5);
  uint256 internal constant DEPOSIT = 100_000e18;
  uint256 internal constant PRINCIPAL = 50_000e18;
  uint256 internal constant FEE = 50_000e18;
  uint256 internal constant PROTOCOL_FEE_BPS = 500; // 5%

  bytes32 internal constant ROUTE = keccak256("I05-route");
  bytes32 internal constant FILL = keccak256("I05-fill");

  function setUp() public {
    asset = new MockERC20("Mock LINK", "mLINK");
    vault = new LaneVault4626(IERC20(address(asset)), "Lane Vault LP", "lvLP", 2 days, address(this));

    asset.mint(address(this), DEPOSIT);
    asset.approve(address(vault), type(uint256).max);

    vault.setPauseFlags(false, false, false);
    vault.setSettlementAdapter(ADAPTER);
    vault.setPolicy(1000, 6000, 2000, PROTOCOL_FEE_BPS, 1000);
    vault.deposit(DEPOSIT, address(this));

    // 正常的跨链结算：费用真实到账
    vault.reserveLiquidity(ROUTE, PRINCIPAL, uint64(block.timestamp + 1 days));
    vault.executeFill(ROUTE, FILL, PRINCIPAL);
    asset.mint(address(vault), FEE);
    vm.prank(ADAPTER);
    vault.reconcileSettlementSuccess(FILL, PRINCIPAL, FEE);
  }

  /* ------------------------------------------------------------------ */
  /* (a) 协议费提取不改变单位权益 —— 证伪"双扣"（预期 GREEN）            */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_protocolFeeClaimPreservesUnitValue() public {
    uint256 unitBefore = vault.previewRedeem(1e18);
    uint256 navBefore = vault.totalAssets();
    uint256 supplyBefore = vault.totalSupply();

    uint256 accrued = vault.protocolFeeAccruedAssets();
    assertGt(accrued, 0, "protocol fee accrued from real settlement income");

    vault.claimProtocolFees(address(0xFEE), accrued);

    uint256 unitAfter = vault.previewRedeem(1e18);

    emit log_named_uint("unit NAV before claim", unitBefore);
    emit log_named_uint("unit NAV after  claim", unitAfter);

    // 双口径下 protocolFee 在 NAV 与可提额度各扣一次，但对"单位权益"的净影响必须为 0
    assertEq(unitAfter, unitBefore, "I-05a: fee claim must not move unit NAV");
    assertEq(vault.totalSupply(), supplyBefore, "supply untouched");
    assertEq(vault.totalAssets(), navBefore, "NAV untouched by the claim itself");
  }

  /* ------------------------------------------------------------------ */
  /* (b) 协议费提取不改变可提额度（预期 GREEN）                          */
  /* ------------------------------------------------------------------ */

  function test_CONTROL_protocolFeeClaimPreservesAvailableLiquidity() public {
    uint256 availBefore = vault.availableFreeLiquidityForLP();
    uint256 accrued = vault.protocolFeeAccruedAssets();

    vault.claimProtocolFees(address(0xFEE), accrued);

    assertEq(vault.availableFreeLiquidityForLP(), availBefore, "I-05b: claim must not change withdrawable liquidity");
  }

  /* ------------------------------------------------------------------ */
  /* (c) 靶点：全部份额权益应可即时兑现（预期 RED）                      */
  /* ------------------------------------------------------------------ */

  function test_HOLD_I05_fullShareValueMustBeWithdrawable() public {
    // 常态：reserved = inFlight = 0，未暂停
    assertEq(vault.reservedLiquidityAssets(), 0, "nothing reserved");
    assertEq(vault.inFlightLiquidityAssets(), 0, "nothing in flight");
    assertFalse(vault.globalPaused(), "not paused");

    uint256 claimable = vault.previewRedeem(vault.balanceOf(address(this)));
    uint256 withdrawable = vault.maxWithdraw(address(this));

    emit log_named_uint("previewRedeem (NAV)     ", claimable);
    emit log_named_uint("maxWithdraw  (cash)     ", withdrawable);
    emit log_named_uint("gap                     ", claimable - withdrawable);

    // 性质断言：无外部占用时，账面权益应可全额兑现 —— 现状预期 RED
    assertEq(withdrawable, claimable, "I-05c: with no reservations, full share value must be redeemable");
  }
}
