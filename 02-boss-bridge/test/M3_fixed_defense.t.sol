// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

import { L1Token } from "../src/L1Token.sol";
import { L1BossBridgeFixed } from "../src_fixed/L1BossBridgeFixed.sol";
import { L1VaultFixed } from "../src_fixed/L1VaultFixed.sol";
import { FalseReturnToken } from "./base/Tokens.sol";

/// @title M3 — 用 M1/M2 的同一批攻击去打修复版，验证全部失效
/// @notice 每个用例对应一条攻击路径，断言点从"攻击成功"翻转为"被拦截"。
///         最后一个用例验证修复没有把功能一起打死。
contract M3FixedDefense is Test {
    uint256 internal constant LIMIT = 100_000e18;

    address internal deployer = makeAddr("m3deployer");
    address internal user = makeAddr("m3user");
    address internal victim = makeAddr("m3victim");
    address internal attacker = makeAddr("m3attacker");
    Account internal operator = makeAccount("m3operator");

    L1Token internal token;
    L1BossBridgeFixed internal bridge;
    L1VaultFixed internal vault;

    function setUp() public {
        vm.startPrank(deployer);
        token = new L1Token();
        bridge = new L1BossBridgeFixed(IERC20(address(token)), LIMIT);
        vault = bridge.vault();
        bridge.setSigner(operator.addr, true);
        token.transfer(user, 200_000e18);
        vm.stopPrank();
    }

    // =====================================================================
    // I7 —— 第三方消费他人额度
    // =====================================================================

    function test_M3_I7_thirdPartyDepositIsRejected() public {
        deal(address(token), victim, 1_000e18);
        vm.prank(victim);
        token.approve(address(bridge), 1_000e18);

        vm.prank(attacker);
        vm.expectRevert(L1BossBridgeFixed.L1BossBridgeFixed__CallerNotDepositor.selector);
        bridge.depositTokensToL2(victim, attacker, 1_000e18);

        assertEq(token.balanceOf(victim), 1_000e18, "victim funds untouched");
    }

    // =====================================================================
    // I1 —— vault 自转账空转铸币 / false-return token
    // =====================================================================

    function test_M3_I1_vaultSelfTransferIsRejected() public {
        _depositAs(user, user, 10_000e18);
        uint256 vaultBefore = token.balanceOf(address(vault));

        // 基线里这条调用会把 vault 自己当 from 空转一次并照发 Deposit
        vm.prank(attacker);
        vm.expectRevert(L1BossBridgeFixed.L1BossBridgeFixed__CallerNotDepositor.selector);
        bridge.depositTokensToL2(address(vault), attacker, 10_000e18);

        assertEq(token.balanceOf(address(vault)), vaultBefore, "no phantom deposit");
        assertEq(bridge.depositCount(), 1, "no extra depositId minted");
    }

    function test_M3_I1_falseReturnTokenIsRejected() public {
        FalseReturnToken weird = new FalseReturnToken();
        L1BossBridgeFixed weirdBridge = new L1BossBridgeFixed(IERC20(address(weird)), LIMIT);

        weird.mint(user, 100e18);
        vm.prank(user);
        weird.approve(address(weirdBridge), 100e18);

        vm.prank(user);
        vm.expectRevert(); // SafeERC20FailedOperation
        weirdBridge.depositTokensToL2(user, user, 100e18);

        assertEq(weird.balanceOf(address(weirdBridge.vault())), 0, "nothing locked");
    }

    // =====================================================================
    // I4 —— 限额不再可回收
    // =====================================================================

    function test_M3_I4_limitIsNotRecyclableByWithdrawal() public {
        _depositAs(user, user, LIMIT);
        assertEq(bridge.totalDeposited(), LIMIT);

        uint256 dl = block.timestamp + 1 days;
        (uint8 v, bytes32 r, bytes32 s) = _sign(user, LIMIT, 1, dl);
        vm.prank(user);
        bridge.withdrawTokensToL1(user, LIMIT, 1, dl, v, r, s);
        assertEq(token.balanceOf(address(vault)), 0, "vault emptied legitimately");

        // 基线里这里会成功：余额归零 → 额度"复生"
        vm.prank(user);
        vm.expectRevert(L1BossBridgeFixed.L1BossBridgeFixed__DepositLimitReached.selector);
        bridge.depositTokensToL2(user, user, 1);
    }

    // =====================================================================
    // I3 —— 重放 / 过期 / 跨合约复用
    // =====================================================================

    function test_M3_I3_replayIsRejectedByNonce() public {
        _depositAs(user, user, 20e18);
        uint256 dl = block.timestamp + 1 days;
        (uint8 v, bytes32 r, bytes32 s) = _sign(user, 10e18, 7, dl);

        vm.prank(user);
        bridge.withdrawTokensToL1(user, 10e18, 7, dl, v, r, s);
        assertTrue(bridge.usedNonce(7), "nonce consumed");

        vm.prank(user);
        vm.expectRevert(L1BossBridgeFixed.L1BossBridgeFixed__NonceAlreadyUsed.selector);
        bridge.withdrawTokensToL1(user, 10e18, 7, dl, v, r, s);

        assertEq(token.balanceOf(address(vault)), 10e18, "vault not drained twice");
    }

    function test_M3_I3_expiredSignatureIsRejected() public {
        _depositAs(user, user, 10e18);
        uint256 dl = block.timestamp + 1 hours;
        (uint8 v, bytes32 r, bytes32 s) = _sign(user, 10e18, 1, dl);

        vm.warp(dl + 1);
        vm.prank(user);
        vm.expectRevert(L1BossBridgeFixed.L1BossBridgeFixed__Expired.selector);
        bridge.withdrawTokensToL1(user, 10e18, 1, dl, v, r, s);
    }

    function test_M3_I3_crossContractReplayIsRejected() public {
        L1BossBridgeFixed twin = new L1BossBridgeFixed(IERC20(address(token)), LIMIT);
        twin.setSigner(operator.addr, true);

        _depositAs(user, user, 10e18);
        uint256 dl = block.timestamp + 1 days;
        // 签名按主 bridge 的域生成
        (uint8 v, bytes32 r, bytes32 s) = _sign(user, 10e18, 1, dl);

        vm.prank(user);
        vm.expectRevert(L1BossBridgeFixed.L1BossBridgeFixed__Unauthorized.selector);
        twin.withdrawTokensToL1(user, 10e18, 1, dl, v, r, s);
    }

    // =====================================================================
    // I5 / I6 —— 任意 call 与无限额度都不存在了
    // =====================================================================

    function test_M3_I5_arbitraryCallEntrypointRemoved() public {
        (bool sendOk,) = address(bridge).call(
            abi.encodeWithSignature("sendToL1(uint8,bytes32,bytes32,bytes)", uint8(0), bytes32(0), bytes32(0), bytes(""))
        );
        assertFalse(sendOk, "sendToL1 selector must not exist");

        (bool approveOk,) = address(vault).call(
            abi.encodeWithSignature("approveTo(address,uint256)", attacker, type(uint256).max)
        );
        assertFalse(approveOk, "vault.approveTo must not exist");
    }

    function test_M3_I6_vaultGrantsNoAllowance() public {
        assertEq(token.allowance(address(vault), address(bridge)), 0, "no blanket approval over vault");
        _depositAs(user, user, 10e18);
        assertEq(token.allowance(address(vault), address(bridge)), 0, "still zero after deposit");
    }

    // =====================================================================
    // I2 —— depositId 单调且唯一
    // =====================================================================

    function test_M3_I2_depositIdIsMonotonic() public {
        _depositAs(user, user, 1e18);
        _depositAs(user, user, 1e18);
        assertEq(bridge.depositCount(), 2, "monotonic counter");

        vm.recordLogs();
        _depositAs(user, user, 1e18);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        Vm.Log[] memory dep = _depositLogs(logs);
        assertEq(dep.length, 1);
        assertEq(dep[0].topics.length, 4, "depositId/from/to indexed");
        assertEq(uint256(dep[0].topics[1]), 3, "third deposit carries id 3");
    }

    // =====================================================================
    // 功能性：修复不能把正常业务打死
    // =====================================================================

    function test_M3_legitDepositAndWithdrawalStillWork() public {
        uint256 amount = 500e18;
        _depositAs(user, victim, amount);
        assertEq(token.balanceOf(address(vault)), amount);
        assertEq(bridge.depositCount(), 1);

        uint256 dl = block.timestamp + 1 days;
        (uint8 v, bytes32 r, bytes32 s) = _sign(victim, amount, 42, dl);
        uint256 before = token.balanceOf(victim);

        bridge.withdrawTokensToL1(victim, amount, 42, dl, v, r, s);

        assertEq(token.balanceOf(victim), before + amount, "legit withdrawal paid out");
        assertEq(token.balanceOf(address(vault)), 0);
        assertTrue(bridge.usedNonce(42));
    }

    // =====================================================================
    // helpers
    // =====================================================================

    function _depositAs(address from, address l2Recipient, uint256 amount) internal {
        vm.startPrank(from);
        token.approve(address(bridge), amount);
        bridge.depositTokensToL2(from, l2Recipient, amount);
        vm.stopPrank();
    }

    function _sign(
        address to,
        uint256 amount,
        uint256 nonce,
        uint256 deadline
    )
        internal
        view
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        // 直接用合约暴露的 digest，避免测试侧自建 EIP-712 域导致漂移
        return vm.sign(operator.key, bridge.hashWithdrawal(to, amount, nonce, deadline));
    }

    function _depositLogs(Vm.Log[] memory logs) internal pure returns (Vm.Log[] memory out) {
        bytes32 sig = keccak256("Deposit(uint256,address,address,uint256)");
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length == 4 && logs[i].topics[0] == sig) ++count;
        }
        out = new Vm.Log[](count);
        uint256 k;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length == 4 && logs[i].topics[0] == sig) out[k++] = logs[i];
        }
    }
}
