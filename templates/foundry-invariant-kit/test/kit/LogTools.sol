// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Vm } from "forge-std/Vm.sol";

/// @title LogTools — 事件日志筛选（可复用骨架）
/// @notice 踩过的坑：一次业务调用往往同时产生标准库事件（ERC20 `Transfer`、
///         ERC721 `Transfer` 等）与业务事件。直接按 `logs.length` 断言必然错位，
///         必须先按 `topic0` 或 `emitter` 过滤再计数/解码。
abstract contract LogTools {
    /// @dev 按事件签名过滤（适用于没有 indexed 参数的事件，此时 topics 只有签名）
    function _logsByTopic0(Vm.Log[] memory logs, bytes32 topic0) internal pure returns (Vm.Log[] memory out) {
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic0) ++count;
        }
        out = new Vm.Log[](count);
        uint256 k;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == topic0) out[k++] = logs[i];
        }
    }

    /// @dev 按发射方过滤 —— 当同一签名被多个合约发射时使用
    function _logsByEmitter(Vm.Log[] memory logs, address emitter) internal pure returns (Vm.Log[] memory out) {
        uint256 count;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter) ++count;
        }
        out = new Vm.Log[](count);
        uint256 k;
        for (uint256 i; i < logs.length; ++i) {
            if (logs[i].emitter == emitter) out[k++] = logs[i];
        }
    }

    /// @dev 断言"恰好一条"，并返回它，省掉每处都写 length 检查
    function _only(Vm.Log[] memory logs) internal pure returns (Vm.Log memory log) {
        require(logs.length == 1, "LogTools: expected exactly one log");
        return logs[0];
    }
}
