# F-03 · 未绑定链等价于授权零 emitter

**定级**：P2 — 机制已证实、可达性未验证 — 已补丁（`patches/0001-messagereceiver-reject-zero-emitter.diff`）

## 位置

- `contracts/src/MessageReceiver.sol:12` — `mapping(uint16 => bytes32) public authorizedEmitters`
- `contracts/src/MessageReceiver.sol:50-51` — 先写 `processedVaas`
- `contracts/src/MessageReceiver.sol:63-65` — 判权用相等比较
- 仓库自己的两处修补：`HollarBaseFacilitator.sol:139-143`、`HollarBaseVault.sol:257-261`

## 路径

未写过的 mapping 键读 0，判权是 `authorizedEmitters[sourceChain] != sourceAddress`，于是**"这条链没绑定"与"这条链授权了 `0x00…00`"在代码里是同一件事**。任何 `emitterChainId` 指向未绑定链、`emitterAddress` 为 0 的 VAA 都能通过基类检查，落到 `_processMessage`。

这不是我从外部推断的。仓库在两个 PSM 合约里针对同一个缺省打了补丁，并在注释里写了原因：

> The inherited emitter check compares against `authorizedEmitters[chain]`, which is `bytes32(0)` for every chain nobody bound — so a VAA carrying a zero emitter matches the mapping default on any unbound chain, this one included until `setBaseEmitter` runs.
> — `contracts/src/psm/HollarBaseFacilitator.sol:139-143`

`BasejumpReceiver` 与 `OracleReceiver` 没有这层补丁。

## 加重情节：放弃所有权后不可修复

跨链预言机的 receiver 在迁移末尾被 `setOwner(0)`（`migrations/definitions/oracle-relay-ethereum/011-renounce@receiver.ts:12-16`）。同一次 renounce 让 `setAuthorizedEmitter`（`MessageReceiver.sol:84-86`）与 `_authorizeUpgrade`（`:74-76`）永久失效。所以任何在 renounce 前未被绑定的链，其缺省状态**永久不可修复**，只能重新部署。这让它从"配置疏漏"变成"一次性决策，事后不可逆"。

## 影响

对一个未绑定的链，一条零 emitter 的 VAA 会被当成合法消息：`BasejumpReceiver` 会据此在 landing 上支付；`OracleReceiver` 会把它当价格更新写进下游预言机。

## 可达性：未验证

Wormhole 的 `emitterAddress` 是发布合约的地址，理论上不可能为 0。所以这是**纵深防御缺口，不是可利用路径**——我把它定在 P2 而不是 P1，就是这个原因。真正决定它是否可利用的是 Wormhole 核心，不在这个仓库里。

## 证据

`tests/_poc_/T02_zero_emitter_accepted.t.sol` 与 `tests/_holds_/T02_zero_emitter_rejected_by_psm.t.sol`，输入统一为 `{emitterChainId: 999, emitterAddress: 0x00…00}`，999 从未被绑定：

| 用例 | 基线 | 补丁态 |
| --- | --- | --- |
| `BasejumpReceiver` 接受并触发池子支付 | PASS | FAIL `NotAuthorizedEmitter` |
| `OracleReceiver` 接受并写入下游预言机 | PASS | FAIL `NotAuthorizedEmitter` |
| 已绑定链上拒绝零 emitter（反向对照） | PASS | PASS |
| `HollarBaseVault` 拒绝 | PASS | PASS |
| `HollarBaseFacilitator` 拒绝 | PASS | PASS |
| vault 在绑定前拒绝正确 emitter | PASS | PASS |

## 修复

```solidity
function _onlyAuthorizedEmitter(uint16 sourceChain, bytes32 sourceAddress) internal view {
    if (sourceAddress == bytes32(0)) revert NotAuthorizedEmitter();
    if (authorizedEmitters[sourceChain] != sourceAddress) revert NotAuthorizedEmitter();
}
```

一处判断、零存储改动、零接口改动。放在基类而不是逐个继承者：四个继承者共用这条路，改一处覆盖全部。PSM 自己的 `emitterFrozen` 保留，因为它还承担"绑定后不可改"的语义。

## 残余风险

1. 可达性仍然未验证——补丁关掉了缺省，但"能否构造 emitter=0 的 VAA"取决于 Wormhole 核心。
2. 不解决 `setAuthorizedEmitter` 覆盖式轮换**不发事件**的问题（见 F-08）。
