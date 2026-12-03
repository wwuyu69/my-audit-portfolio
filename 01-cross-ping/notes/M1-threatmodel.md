# M1 — 威胁模型与不变式（Threat Model & Invariants）

- 项目：`01-cross-ping`（Vara → Ethereum Ping）
- 上游：`https://github.com/gear-foundation/vara-eth-cross-ping`（`main`）
- 依据：M0 范围（`M0-scope.md`）——深度审查对象 A1–A5，Rust 侧只读，桥协议本体为外部信任假设
- 规范基准：Vara 官方 [Vara → Ethereum App Guide](https://wiki.vara.network/docs/vara-network/bridge/developer-guide-vara-eth)（下称"官方参考实现"）。该文档明确：`BeefyClient` 认证 Vara 终局性，`MessageQueue` 校验叶子在已注册 root 中的包含性并派发，**"Your application still decides which source actor and payload it accepts"** —— 即应用层认证是接收方义务，不是桥的义务。
- 阶段约束：本文件只给威胁模型、不变式与代码嫌疑位置；不含完整攻击路径与修复代码。

---

## 1. 威胁模型

### 1.1 对手定义

| 维度 | 假设 |
|---|---|
| 链上能力 | 可向以太坊（Hoodi/任意 EVM）发送任意交易，含直接调用任意合约的任意 public/external 函数 |
| 中继面能力 | 可伪造、篡改、重放、乱序投递 relayer 提交的数据（即：可自建恶意 relayer；可截获并重放合法的 `processMessage` 调用；可构造任意 `(nonce, source, destination, payload)` 组合尝试投递） |
| 不具备 | 不破解 BEEFY/GRANDPA 签名、不伪造 Merkle proof、不控制 MessageQueue 代理合约、不劫持诚实 relayer 的私钥（后两项单列为"升级假设"，见 1.4） |
| 目标 | 让接收方产生一条**看起来来自 Vara 程序、实则未发生**的 `PongEmitted`；或让同一条真实消息被**重复计用**；或让诚实 relayer 投递**错误的参数组合** |

### 1.2 资产（按被破坏后的影响排序）

1. **`PongEmitted` 事件的真实性**——它是本项目唯一的对外状态转移产物。任何下游消费方（索引器、后端、未来的资产释放逻辑）只能看到这个事件。事件一旦可被任意地址伪造，"跨链到达"这一事实就失去意义。
2. **应用层幂等性**——同一条逻辑消息被计用多次。样例本身只是 emit，但这是"ping→pong"模板被复制到代币/NFT/积分场景时的直接放大器。
3. **中继参数的语义正确性**（`nonce` / `blockNumber` / `messageHash` 三元组）——错误组合会让诚实 relayer 提交一个"proof 合法但对应另一条消息"的调用。
4. **Relayer 私钥与交易序列**——单点、热私钥、无最小权限。
5. **运维者与用户的"已投递"认知**——`txHash` 被当作终局确认。

### 1.3 核心风险点（3 个，按信任链顺序）

**R1（最核心）：唯一的认证锚点应该存在，但它不在代码里。**
官方参考实现的接收器把认证写成四条硬约束：`msg.sender == messageQueue(proxy)`、`source == varaSource`、`payload.length == 32`、`pingId != 0 && !received[pingId]`。而 A1 的 `PingReceiver` 是一个**零存储、零构造参数、零 immutable、无 `msg.sender` 判断**的合约：它的 `handleMessage` 与"桥"之间不存在任何代码级绑定。结果是：安全性完全寄托于"没有人会直接调用它"这一非技术假设，而对手定义恰好允许直接调用。这一条同时吞掉了"来源真实性"和"应用层防重放"两个目标。

**R2：中继层把"关联"当成了"验证"。**
A2 的双 Map 只在**哈希**这一个维度做匹配（`vara.ts:54,56,72,75`）；MQ 事件自带的 nonce 字段从未被读取比对，`nonce` 一律取自 `PingSent`（`vara.ts:57,76`）；`blockNumber` 取自 MQ 事件所在块（`vara.ts:51`），而官方要求的是**包含该消息的已注册快照块**，二者不等价。三元组的两个分量没有交叉校验，属"假设成立"而非"已强制"。

**R3：可确认性的缺失被日志掩盖。**
`main.ts:27-31` 只区分 `result.error` 与打印 `txHash`，没有回读 `MessageProcessed` / 接收方事件，也没有重试或对账状态；`wait: true`（`main.ts:21`）在官方文档中被点名为"等待注册而非 maturity"（对 `@gear-js/bridge@0.2.0` 明确如此，本仓库锁定 `^0.1.1`）。因此"成功"这个词在代码中没有定义，只在 console 里有定义。

### 1.4 外部信任假设（M0 已声明，此处具名化）

| # | 假设 | 若不成立 |
|---|---|---|
| T1 | MessageQueue 代理合约不可升级为恶意实现 | 全部不变式失效，接收方无任何独立防线（因 R1） |
| T2 | BEEFY 终局性与 Merkle root 注册不可伪造 | 同上 |
| T3 | `@gear-js/bridge` / `viem` / `@gear-js/api` 行为符合文档 | 中继侧参数与 proof 语义不可信 |
| T4 | 部署者不会把 `MESSAGE_QUEUE_PROXY_ADDRESS` 配成任意地址 | 见 I6 |
| T5 | 源端 Rust 程序确实发送 `payload = program_id`（32 字节）且 `destination` 正确 | 见 I0（源端语义基线），只读核对，不审 Rust 缺陷 |

---

## 2. 核心不变式清单

> 记法：`I#` = 不变式编号；"强制点"= 代码中**本应**存在该校验的位置；"现状"三态为 **缺失 / 部分 / 存在**。全部结论均绑定前提 T1–T5。

### I0 — 源端语义基线（Read-Only 参照，非缺陷判定对象）
源端发出的跨链消息必须满足：`payload` 恰为 32 字节的源 actor 标识、`destination` 为预期接收合约、`nonce` 为桥返回的**完整**值。
- 强制点：`cross-ping/app/src/lib.rs:54`（`payload = exec::program_id()`）、`:76`（`nonce.as_u64()`）、`ping-receiver` 侧的长度/类型校验。
- 现状：**部分**。`payload` 恒等于 program_id ⇒ **同一程序发出的所有 ping 的 payload 完全相同**，payload 本身不携带消息唯一性；官方的 `pingId` 语义在此被"程序身份"替代，唯一性只能由桥 nonce 提供。`nonce` 经 `as_u64()` 收窄，而官方要求保留完整 `U256`（`bigint`，非 `number`）。

### I1 — 调用者真实性：`handleMessage` 只能由已配置的 MessageQueue 代理调用
- 强制点：`ping-receiver/contracts/ping-receiver.sol:11`（函数入口，需 `msg.sender` 断言）+ 需要构造期注入的不可变 `messageQueue` 地址（合约当前无构造函数）。
- 现状：**缺失（完全）**。`A1:8-13` 无任何状态变量、无 modifier、无 `msg.sender` 引用；`A1:11` 的 `external override` 对全网开放。relayer 侧虽然持有 `MESSAGE_QUEUE_PROXY_ADDRESS`（`A4:10`），但**该值从未跨越信任边界传入合约**，两端之间不存在绑定关系。
- 证据锚点：`A1:11-13`；`A4:10`；`A3:20`。

### I2 — 源链身份绑定：接收方只接受来自预期 Vara actor 的消息
- 强制点：`A1:11`（`source` 与预期 actor 比较）+ `payload` 的长度/内容校验（`A1:11` 的第二个参数当前无名、被丢弃）。
- 现状：**缺失（完全）**。`A1:11` 直接采用调用者提供的 `sender`；`A1:13` 将其原样写进事件，无任何期望值可比。relayer 侧的 `CROSS_PING_PROGRAM_ID`（`A4:7`）只用于 Sails IDL 订阅（`A2:29`），**不参与**对 `source` 的任何断言，也不校验 `destination`。
- 补充：由于 `payload` 被丢弃（`A1:11`），"payload 完整性"这一条在当前实现中**不可判定**——合约没有任何机会检查它。
- 证据锚点：`A1:11-13`；`A4:7`；`A2:27-29`；`A3:13-25`。

### I3 — 应用层幂等：同一逻辑消息至多产生一次效果
- 强制点：`A1` 需要一条按消息标识索引的已处理记录（storage mapping）+ 重复判定（`A1:9-13` 区域整体）。
- 现状：**缺失（链上）/ 部分（中继）**。
  - 链上：`A1:9-13` 无 storage、无 `received` 集，事件与状态无关联；重复调用 ⇒ 重复 `PongEmitted`。当前唯一的防重放依赖是桥 nonce（T1/T2 承担），而官方明确建议**应用层再用自己的 ID 防一次**，理由是同一逻辑动作可能在两个不同 nonce 下被发送。
  - 中继：`A2:13-14` 的两个 `Map` 是**进程内易失状态**，重启即清空；`A2:58,77` 匹配后即 `delete`；`A3` 全流程无幂等键、无持久化、无重试对账。
- 证据锚点：`A1:9-13`；`A2:13-14,56-63,75-83`；`A3:9-35`。

### I4 — 三元组一致性：`messageHash ↔ nonce ↔ blockNumber` 必须相互印证
- 强制点：`A2:54`（取 MQ 事件哈希时，需同时取出并比对 MQ 事件自带的 nonce）、`A2:56-57,75-76`（匹配成功时需回验 nonce 与 blockNumber 归属）、`A4:22-25`（IDL 声明的类型必须与链上真实 ABI 一致）。
- 现状：**部分 / 存在未验证的耦合**。
  - `A2:54` 只取 `event.data[1]` 作为哈希，`event.data[0]`（nonce 位）从未被读取；`A2:57,76` 的 `nonce` 一律来自 `PingSent`，因此"只要哈希对上就采信 nonce"是**假设**，不是校验。
  - `A2:51` 的 `blockNumber` 取自 MQ 事件所在块，而官方要求的是包含该消息的**已注册快照块**（并需校验该块号对应的 root 已 mature）；`A2:62` 把 early 路径的 blockNumber 与后续 `PingSent` 配对，也未验证二者属同一消息。
  - `A2:54` 使用 `event.data[1]` 位置索引，未校验事件字段形状/长度；`A4:23` 声明 `nonce: opt u64`，与官方"完整 U256"要求不一致（与 I0 的 `as_u64()` 同源）。
- 证据锚点：`A2:51,54,56-62,73,75-79`；`A4:22-25`；`cross-ping/app/src/lib.rs:76`。

### I5 — 可确认性：只有"链上效果"才算投递成功
- 强制点：`A3:27-31`（成功分支应回读 receipt，匹配 `MessageProcessed` 与接收方事件/状态，而非仅打印 `txHash`）；`A2:56-63`（匹配后应保留可对账的记录而非 `delete`）。
- 现状：**缺失**。`A3:27` 仅判断 `result.error`；`A3:30` 只打印 `txHash`；`A3:21` 的 `wait: true` 语义（等注册 vs 等 maturity）未经核实；`A2:58,77` 在派发后即销毁关联状态，失败后无法重放或对账。
- 后果定位：这属于**报告面**缺陷——它不制造伪造，但会让"已投递"与"已入队"混为一谈，进而掩盖 I1–I4 的触发。

### I6 — 配置完整性：缺失/错误配置必须 fail-closed
- 强制点：`A4:5-11`（每个 `process.env` 读取后的存在性与格式校验）、`A5:11`（私钥）、`A2:23`（RPC URL）、`A4:10`（MQ 代理地址必须与链上真实代理一致）。
- 现状：**混合**。全部为 `as string` / `as 0x${string}` 断言，无一处运行时校验（`A4:5-11`）。`undefined` 类缺失多数会因库抛错而"崩掉"（形式上 fail-closed）；但**格式合法而值错误**（把 MQ 地址换成任意地址、把 RPC 指向恶意节点）会静默跑通（fail-open）。`A5:11` 无任何私钥格式/来源校验，热私钥直入构造器。
- 证据锚点：`A4:5-11`；`A5:6-16`；`A2:23`；`A3:20`。

### I7 — 活性：单条畸形事件不得使整条监听流静默失效
- 强制点：`A2:71-84`（回调内的解析与类型转换需要隔离/兜底）、`A2:73`（`BigInt(data.nonce)` 在 `nonce` 为 `None` 时无兜底）、`A2:41-65`（`for` 循环内单条异常未隔离）。
- 现状：**部分**。`A2:73` 直接 `BigInt(data.nonce)`，而 IDL 允许 `nonce` 为 `opt u64` 的空值（`A4:23`）；`A2:42-43` 对 `createdAtHash` 缺失做了 return（有兜底），但 `A2:51` 的 `await` 与 `A2:54` 的位置索引无兜底；`A2:53-64` 循环内一条异常会影响同批其余事件。此类失败是**静默丢消息**，与 I5 叠加后不可观测。
- 证据锚点：`A2:41-65,71-84`；`A4:22-25`。

### 2.x 汇总矩阵

| 不变式 | A1 合约 | A2 vara.ts | A3 main.ts | A4 config.ts | A5 ethereum.ts |
|---|---|---|---|---|---|
| I1 调用者真实性 | **缺失** 11-13 | — | — | 值存在未传递 10 | — |
| I2 源身份绑定 | **缺失** 11-13 | 不涉及 27-29 | 不透传期望值 13-25 | 值存在未使用 7 | — |
| I3 幂等 | **缺失** 9-13 | 部分/易失 13-14,58,77 | 无幂等键 9-35 | — | — |
| I4 三元组一致性 | — | 部分 51,54,57,76 | 透传 13-25 | 类型偏差 23 | — |
| I5 可确认性 | — | 状态即毁 58,77 | **缺失** 27-31 | — | — |
| I6 配置 fail-closed | — | 23 | 20 | **缺失** 5-11 | 11 |
| I7 活性 | — | 部分 41-65,73 | try/catch 12-34 | 23 | — |

---

## 3. 与 M0 登记项的收敛

M0 §3.5 登记的"接口契约差异"在此**关闭**：`ping-receiver.sol:11` 的签名 `handleMessage(bytes32 source, bytes calldata payload)` 与官方文档规定的队列调用签名**一致**；差异仅在命名（README 称 `IMessageQueueReceiver`，合约自定义 `IMessageHandler`）与**语义**——官方参考接收器在同一签名下还有四条硬约束，本合约一条都没有。因此该项从"可能接不上线"降级为"接线正确、认证缺失"，归入 I1/I2。

## 4. M2 预告（不在本阶段展开）

对 I1、I2、I3、I4 做可达性论证与最小复现（本地 hardhat 网络内以任意 EOA 直接调用、以重复参数重放、以篡改三元组驱动中继），产出"证据强度"分级；对 I5/I6/I7 归入报告面与加固建议，不升格为可利用漏洞。
