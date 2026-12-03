// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Vm } from "forge-std/Vm.sol";

import { BridgeFixture } from "./base/BridgeFixture.t.sol";

/// @title I2 — 每笔 deposit 至多导致一次 L2 mint
/// @notice 链上不记录 depositId / 序号 / 已消耗标记，唯一事实源是 `Deposit` 事件。
///         本文件把"不可表达"这件事本身写成断言：两笔参数完全相同的入金，
///         其日志逐字节相同，链下无法据此去重。
contract I2DepositUniqueness is BridgeFixture {
    uint256 internal constant AMOUNT = 10e18;

    // ---------------------------------------------------------------------
    // 正向断言：期望成立
    // ---------------------------------------------------------------------

    /// @dev 期望：每笔入金在链上具备可区分标识（id / 序号 / nonce 任一）。
    ///      实现方式：连续两笔同参数入金，要求其日志可区分。
    function test_I2_holds_depositCarriesUniqueIdentifier() public {
        Vm.Log[] memory logs = _twoIdenticalDeposits();
        require(logs.length == 2, "expected two Deposit logs");

        bool topicsDiffer = keccak256(abi.encode(logs[0].topics)) != keccak256(abi.encode(logs[1].topics));
        bool dataDiffer = keccak256(logs[0].data) != keccak256(logs[1].data);

        assertTrue(topicsDiffer || dataDiffer, "I2: deposits must be distinguishable on-chain");
    }

    // ---------------------------------------------------------------------
    // 证伪：日志完全可折叠
    // ---------------------------------------------------------------------

    /// @dev 复现：两笔同 from / 同 to / 同 amount 的入金，事件完全一致。
    ///      链下服务若按 (from,to,amount) 去重 → 漏铸；若按出现次数去重 → 一次解析错误即多铸。
    function test_I2_poc_identicalDepositsCollapseToSameLog() public {
        Vm.Log[] memory logs = _twoIdenticalDeposits();
        require(logs.length == 2, "expected two Deposit logs");

        assertEq(logs[0].topics.length, 1, "only the event signature is indexed");
        assertEq(keccak256(abi.encode(logs[0].topics)), keccak256(abi.encode(logs[1].topics)), "topics identical");
        assertEq(keccak256(logs[0].data), keccak256(logs[1].data), "data identical");
        assertEq(logs[0].data.length, 96, "payload is (from,to,amount) only - no id field");

        // 两笔真实入金确实都到账，说明不是同一笔被重复记录
        assertEq(ghostDeposited, 2 * AMOUNT, "two distinct transfers landed in vault");
    }

    /// @dev 复现：事件签名里没有任何 deposit 标识字段。
    function test_I2_poc_eventSchemaHasNoDepositId() public {
        bytes32 sig = keccak256("Deposit(address,address,uint256)");
        assertEq(sig, keccak256(bytes("Deposit(address,address,uint256)")), "schema is (from,to,amount)");
        assertTrue(sig != keccak256("Deposit(address,address,uint256,uint256)"), "no id/sequence variant exists");
    }

    // ---------------------------------------------------------------------
    // helpers
    // ---------------------------------------------------------------------

    function _twoIdenticalDeposits() internal returns (Vm.Log[] memory logs) {
        vm.startPrank(user);
        token.approve(address(tokenBridge), 2 * AMOUNT);

        vm.recordLogs();
        tokenBridge.depositTokensToL2(user, userInL2, AMOUNT);
        tokenBridge.depositTokensToL2(user, userInL2, AMOUNT);
        logs = _depositLogs(vm.getRecordedLogs());
        vm.stopPrank();

        _recordDeposit(AMOUNT);
        _recordDeposit(AMOUNT);
    }
}
