# M2 — 漏洞可达性论证与本地最小复现（I1 / I3）

- 目标：`ping-receiver`（A1）
- 复现件：`ping-receiver/test/exploit.js`（Hardhat + mocha + node:assert，无额外依赖）
- 运行日志：`M2-poc-run.log`
- 环境：Node `v22.22.3`、hardhat `^2.24.3`、solc `0.8.24`（evm target `paris`）、本地 in-process 网络 `hardhat`
- 前提：**不涉及桥、不涉及 relayer、不涉及任何链上部署**。全部为本地沙盒状态。

## 1. 结论

| 不变式 | 判定 | 证据强度 |
|---|---|---|
| I1 调用者真实性 | **实测确认为"缺失"**：任意随机 EOA 直接调用成功并 emit | 强（明文交易收据 + 事件解析 + 存储快照） |
| I3 应用层幂等 | **实测确认为"缺失"**：相同参数重复 N 次，N 次成功、N 条不可区分事件 | 强（3× 同参 + 5× 变长 payload，均成功） |

复现件 5 个用例全绿：`5 passing (1s)`。

## 2. 关键取证数据（本地 hardhat 网络，每次运行地址随机）

- 攻击者：`ethers.Wallet.createRandom()`，与部署者无关；仅通过 `hardhat_setBalance` 注入 1 ETH 纯 gas（**不构成任何授权关系**）
- 首次调用：`tx.from == attacker`、`tx.to == PingReceiver`、`gasUsed = 24980`、`status = 1`
- 事件：`PongEmitted.sender` 与攻击者自选的 32 字节 `forgedSource` **逐字节相等**
- `payload` 用 40 字节随机数据传入，**无长度约束、无内容校验、被完全丢弃**
- 重复调用：完全相同 `(source, payload)` 连发 3 次 → 3 个不同 txHash、3 次 `status = 1`、3 条事件不可区分（`distinct events = 1`）
- 变体调用：同一 `source` + 5 种不同长度 payload → 5/5 成功
- 结构证据：调用前后 `storage[0..3]` **全为 0** ⇒ 合约不存在"授权地址"与"已处理集合"两类状态
- ABI 证据：外部函数仅 `handleMessage`，构造函数 **0 参数** ⇒ 无 `messageQueue` / `varaSource` 注入点

## 3. 可达性论证（为何这不是理论问题）

1. 入口是 `external`（`ping-receiver.sol:11`），无 modifier、无 `require`、无 `msg.sender` 引用 ⇒ 可达集合 = 全网地址。
2. 合约零存储（`ping-receiver.sol:8-13` 无状态变量）= 结构上无法表达"仅允许 X 调用"或"此消息已处理"，因此 I1/I3 的缺失不是遗漏某一行，而是**没有可承载该约束的数据结构**。
3. 事件是唯一对外产物且不带任何调用者/来源凭证以外的信息 ⇒ 下游无法区分桥派发与 EOA 直调。
4. 官方参考实现（[Vara → Ethereum App Guide](https://wiki.vara.network/docs/vara-network/bridge/developer-guide-vara-eth)）在同一签名下另有四条硬约束；本合约一条未实现 ⇒ 差异是被测实现自身的语义缺口，不是桥的接线问题。

## 4. 影响边界（严格限定，不外推）

- **已证实**：`handleMessage` 无条件可达 + 无幂等。
- **未证实、需在消费方语境下判断**：`PongEmitted` 是否被下游当作"跨链到达"的可信信号。在纯演示用途下影响为"事件可被任意污染"；若本模板被复制为代币/NFT/积分释放的触发信号，则直接升级为价值层缺陷。此判断属**模板复用风险**，需在报告中显式标注前提。
- **不在本 PoC 范围**：I2（source 绑定）、I4（三元组一致性）、I5（可确认性）。I2 的实测证据已由本 PoC 顺带覆盖（攻击者可自选任意 `source` 并被原样 emit），但按计划不在此处判定。

## 5. 复现方式

```sh
cd 01-cross-ping/ping-receiver
npm install          # 已执行，node_modules 已被 .gitignore 覆盖
npx hardhat test test/exploit.js
```

预期输出：`5 passing`，并打印每步的 attacker 地址、txHash、gasUsed、事件 sender 与存储快照。
