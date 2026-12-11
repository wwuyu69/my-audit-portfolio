# F-05 · 源价格时间戳在目的链被丢弃

**定级**：P2 — 已证实 — 未补丁（建议级）

## 位置

- `contracts/src/oracles/OracleReceiver.sol:51` — 解码时丢掉第四个字段
- `contracts/src/oracles/OracleReceiver.sol:52-55` — 两个时间判断都用信封时间
- `contracts/src/oracles/OracleEmitter.sol:59` — 时间戳填的是自己的 `block.timestamp`
- `crates/solana/programs/oracle-emitter/src/instructions/send.rs:115-120` — 填的是 Scope 的真实时间戳
- `crates/solana/programs/oracle-emitter/src/oracle.rs:35-51` — 读出来，全程序再没用过

## 路径

接收端的解码是：

```solidity
(, bytes32 assetId, uint256 price,) = abi.decode(vm.payload, (uint8, bytes32, uint256, uint64));
```

第四个字段（源价格时间戳）被空位接收，随后两个判断都只用 `vm.timestamp`（VAA 信封时间）：

```solidity
if (vaaTimestamp <= latestTimestamp) revert StalePriceUpdate(...);        // 单调性
require(vaaTimestamp + maxPriceAge >= block.timestamp, "Price too stale"); // 新鲜度
```

于是目的链能判断"这条 VAA 有多旧"，不能判断"这个价格有多旧"。

两个源端对这个字段的填法还不一致：EVM 侧填 `block.timestamp`（即发布时刻，不是数据更新时刻）；Solana 侧填 Scope 的 `unix_timestamp`（真实数据时刻）。一个填错、一个填对，到了目的链都一样被丢掉。

源侧的陈旧检查只剩一处：`AggregatorV3Adapter.sol:33`，且 `maxAge = 0` 时关闭（构造函数参数）。Solana 路径**没有任何陈旧检查**——`read_price` 把 `unix_timestamp` 与 `last_updated_slot` 都读出来了，`normalize_to_18dec` 只用价格，`send_price` 直接把时间戳编进载荷就发出去了。

## 影响

上游数据源冻结时（Kamino Scope 停止更新、Chainlink 心跳停），发布者只要继续按当前时间出版消息，目的链就会把一个冻结的价格当成新鲜价格写进 Hydration 的预言机。`maxPriceAge = 300` 保护的是**中继延迟**，不是**价格年龄**。EVM 路径上这层保护由适配器代偿（前提是 `maxAge != 0`）；Solana 路径上没有代偿。

## 建议

1. 接收端把载荷里的时间戳读出来参与判断：`effective = min(payloadTs, vm.timestamp)`，用它做单调性与新鲜度上限；
2. Solana 侧对 `unix_timestamp` 设一个硬上限（例如超过 N 个 slot 就拒绝发布），与 EVM 适配器的 `maxAge` 对齐；
3. `OracleEmitter` 不要用自己的 `block.timestamp` 填这个字段——要么从适配器一并取出源的 `updatedAt`，要么把这个字段定义为"发布时刻"并在接收端明确区分。

## 说明

这一条我没有写成"已造成损失"。它是一个**防护位置的错配**：新鲜度语义完全由信封时间承担，而信封时间与价格年龄无关。是否可造成损失取决于上游 feed 的行为与下游使用方式，两者都不在本仓库。
