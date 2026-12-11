# F-01 · Basejump 快路付款与结算释放解耦

**定级**：P1 — 已证实 — 已补丁（`patches/0002-basejumpreceiver-require-released-settlement.diff`）

## 位置

- `contracts/src/basejump/BasejumpReceiver.sol:29-39` — 交付路径
- `contracts/src/basejump/BasejumpEmitter.sol:91-103` — 源端的顺序论证
- `contracts/src/ntt/interfaces/INttManager.sol:10-12`、`:44-47` — NTT 自己的语义
- 对照：`contracts/src/intents/IntentReceiver.sol:180-193`

## 路径

源链 `BasejumpEmitter.bridgeViaWormhole` 在**同一笔交易**里先做 NTT 结算（`:95-99`），再发快路消息（`:138-139`），且 3 参 `transfer` 硬编码 `shouldQueue = false`，出站限流超限会 revert 整笔。这一段是成立的：快路消息不可能"先出去、结算后失败"。

问题在目标链。`BasejumpReceiver._processMessage` 解出 `TransferPayload` 后直接调 `landing.transfer`，三件事都没做：

1. 不把消息里的 `transferSequence` 与任何结算对应；
2. 不读 NTT manager 的 `isMessageExecuted` / `getInboundQueuedTransfer`；
3. 不设金额上限。

NTT 的接口注释写明了顺序：`isMessageExecuted` 在入站限流之前置真（`INttManager.sol:44-47`），所以"已投递"不等于"已释放"。结算卡在 Hydration 的入站队列里时，池子照付。

## 影响

一条来自被 pin 的 emitter 的合法快路 VAA 到达，池子就按消息里的金额付款，不管结算到没到。缺口以池子余额为限；持续发生时后续用户进入 `pendingTransfers` 队列。

## 证据

`tests/_poc_/T01_settlement_unbound_payout.t.sol`，同一份部署里**没有部署任何 NTT manager**：

```
[PASS] test_POC_payout_without_any_settlement() (gas: 495031)
[PASS] test_POC_replay_is_the_only_guard() (gas: 542972)
```

断言了四件事：`completeTransfer` 不 revert；蚀刻在 `0x…0401` 的 dispatch 记录器被调用一次；`pendingTail() == 0`（走立即支付，不是排队）；反解码出的调用体是 `pallet 79 / call 0` + 消息里的收款人与金额（42 字节，SCALE compact u128 四字节模式）。

## 双轨

| 用例 | 基线 | 补丁态 |
| --- | --- | --- |
| 无结算即付款 | PASS | FAIL `SettlementNotAttested(30,7)` |
| 未 attest 时付款必须被拒 | FAIL | PASS |
| 一份结算只撑一笔付款 | FAIL | PASS |
| manager 未执行时 attest 被拒 | FAIL | PASS |
| 入站排队时 attest 被拒 | FAIL | PASS |
| 结算发给别人时 attest 被拒 | PASS（空过） | PASS |

## 修复

`attestSettlement(bytes)`：验签结算 VAA → `NttPayload.transferOf` 解出 manager message 与金额 → 要求 `transfer.to == landing` → 用 `keccak256(emitterChainId, message)` 向 `INttManager` 求证 `isMessageExecuted` 且 `getInboundQueuedTransfer(...).txTimestamp == 0` → 记入 `settlementCredit[chain][sequence]`，digest 标记已计入。

`_processMessage` 改为从该台账扣减后付款，不足即 `SettlementNotAttested`。

存储全部追加在 `landing` 之后；不新增构造参数；`TransferPayload` 的 wire format 不变，所以源链合约无需同步升级。

`payoutDecimals` 为 0 时按"裁剪单位即付款单位"处理：≤8 位精度精确（NTT 裁剪不改变数值），>8 位精度信用偏小，结果是拒绝而非超付。

## 残余风险

1. 活性依赖一次额外的 `attestSettlement` 调用。无许可，但没人做就不付款——与补丁前"一条消息即付"的可用性不同。Intents 也是这个模式（先 deliver 再 claim）。
2. 信用键是 `(源链, sequence)` 而非 digest，因为 `TransferPayload` 里没有 emitter 字段；改 wire format 会强制源链同步升级，我不接受这个代价。当前部署是一条走廊一个 receiver，键够用。
3. 不改变 F-07（结算到了、快路消息不来）：那种情况下钱仍在池子里。
