// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Test } from "forge-std/Test.sol";
import { Vm } from "forge-std/Vm.sol";
import { MessageHashUtils } from "@openzeppelin/contracts/utils/cryptography/MessageHashUtils.sol";
import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";

import { L1BossBridge } from "../../src/L1BossBridge.sol";
import { L1Vault } from "../../src/L1Vault.sol";
import { L1Token } from "../../src/L1Token.sol";

import { GhostLedger } from "./GhostLedger.t.sol";

/// @title BridgeFixture
/// @notice 基线 `07af2165` 的共享夹具。部署逻辑与上游 `test/L1TokenBridge.t.sol` 的
///         setUp 完全等价：deployer 部署 token → 转给 user 1000e18 → 部署 bridge →
///         取出 vault → 把 operator 注册为 signer。
/// @dev 所有状态变量均为 internal，供 I1–I7 测试复用；本合约不含任何 test* 函数。
abstract contract BridgeFixture is Test, GhostLedger {
    address internal deployer = makeAddr("deployer");
    address internal user = makeAddr("user");
    address internal userInL2 = makeAddr("userInL2");
    /// @dev 无特权攻击者：只能调 external/public 函数
    address internal attacker = makeAddr("attacker");
    /// @dev 受害者：只对 bridge 做过一次 approve 的普通用户
    address internal victim = makeAddr("victim");
    Account internal operator = makeAccount("operator");

    L1Token internal token;
    L1BossBridge internal tokenBridge;
    L1Vault internal vault;

    /// @dev 与上游 setUp 中发放给 user 的初始余额保持一致
    uint256 internal constant USER_INITIAL_BALANCE = 1000e18;

    event Deposit(address from, address to, uint256 amount);

    /// @dev `keccak256("Deposit(address,address,uint256)")` —— 事件无 indexed 参数，
    ///      因此 topics 只有签名本身，data 恰好 96 字节
    bytes32 internal constant DEPOSIT_EVENT_SIG = keccak256("Deposit(address,address,uint256)");

    /// @dev 在一次入金里，日志会同时包含 ERC20 的 `Transfer` 与 bridge 的 `Deposit`，
    ///      断言前必须先按签名过滤，否则计数与解码都会错位。
    function _isDepositLog(Vm.Log memory log) internal pure returns (bool) {
        return log.topics.length == 1 && log.topics[0] == DEPOSIT_EVENT_SIG && log.data.length == 96;
    }

    function _depositLogs(Vm.Log[] memory logs) internal pure returns (Vm.Log[] memory out) {
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (_isDepositLog(logs[i])) ++count;
        }
        out = new Vm.Log[](count);
        uint256 k;
        for (uint256 i; i < logs.length; ++i) {
            if (_isDepositLog(logs[i])) out[k++] = logs[i];
        }
    }

    function setUp() public virtual {
        vm.startPrank(deployer);

        token = new L1Token();
        token.transfer(user, USER_INITIAL_BALANCE);

        tokenBridge = new L1BossBridge(IERC20(address(token)));
        vault = tokenBridge.vault();

        tokenBridge.setSigner(operator.addr, true);

        vm.stopPrank();
    }

    /// @dev 与 `withdrawTokensToL1` 内部构造的 message 完全同构：(target, value, data)
    function withdrawalMessage(address recipient, uint256 amount) internal view returns (bytes memory) {
        return abi.encode(
            address(token), // target
            0, // value
            abi.encodeCall(IERC20.transferFrom, (address(vault), recipient, amount)) // data
        );
    }

    /// @dev 复刻链下 operator 的签名方式：eth_sign 前缀 + keccak256(message)
    function signWithdrawalMessage(
        bytes memory message,
        uint256 privateKey
    )
        internal
        pure
        returns (uint8 v, bytes32 r, bytes32 s)
    {
        return vm.sign(privateKey, MessageHashUtils.toEthSignedMessageHash(keccak256(message)));
    }

    /// @dev 供 I1/I4 建立"已入金"状态：user 授权 → bridge 拉走
    function _depositAs(address from, address l2Recipient, uint256 amount) internal {
        vm.startPrank(from);
        token.approve(address(tokenBridge), amount);
        tokenBridge.depositTokensToL2(from, l2Recipient, amount);
        vm.stopPrank();
        _recordDeposit(amount);
    }
}
