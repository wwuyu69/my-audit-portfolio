# [High] 缺少调用者鉴权与防重放机制（I1 / I3）

| 项 | 值 |
|---|---|
| 项目 | `01-cross-ping`（Vara ↔ Ethereum Cross-Chain Ping） |
| 组件 | Ethereum 接收端 `PingReceiver` |
| 文件 | `ping-receiver/contracts/ping-receiver.sol`（14 行，sha256 `ac067edb…51a499`） |
| 上游仓库 | `https://github.com/gear-foundation/vara-eth-cross-ping`（分支 `main`） |
| 审查类型 | 公开代码独立安全审查（Independent Security Review）——**非**客户委托审计 |
| 审查阶段 | M0 范围 → M1 威胁模型/不变式 → M2 本地最小复现 → M3 归档 |
| 发现编号 | IR-01-cross-ping-001 |
| 关联不变式 | I1（调用者真实性）、I3（应用层幂等）；旁及 I2（源链身份绑定） |
| 日期 | 2026-12-03 |
| 状态 | 已本地复现，证据充分；未向项目方报告（无披露渠道，见 `disclosure_log.md`） |

---

## 1. 摘要

`PingReceiver.handleMessage(bytes32,bytes)` 是一个**无访问控制、无幂等记录**的 `external` 函数：任何以太坊地址（包括无任何角色的随机 EOA）均可直接调用，并把任意自选的 32 字节值作为"源链身份"写进 `PongEmitted` 事件；相同参数可被无限次重复调用，每次都会产生一条与首次**完全不可区分**的事件。

因此，本组件对外发布的唯一状态转移信号（`PongEmitted`）**不携带任何可验证的来源凭证**，且**不具备单次性**。桥（MessageQueue / BEEFY）在本链路上并未被绕过——它根本不在调用路径上。

---

## 2. 严重性（Severity）与影响边界

### 2.1 双评级

| 语境 | 评级 | 依据 |
|---|---|---|
| **本项目当前形态**（仅 emit 一个事件、无资产、无状态） | **Medium** | 无可窃取价值；被破坏的是"事件真实性"这一信号完整性，不是资产。CVSS v3.1 近似：`AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:L/A:N` ≈ **5.3** |
| **作为模板被复用**（代币/NFT 铸造、积分发放、跨链释放凭证） | **High** | 同一份代码被当作"跨链到达"的触发条件时，伪造与重放直接等于**无限增发/重复释放**。CVSS v3.1 近似：`AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:H/A:N` = **7.5** |

本文标题采用 **High**，理由是：该仓库的定位是"minimal working example / reference"，其价值在于被复制。上游 README 明确写着 *"It can serve as a reference for more advanced cross-chain applications (tokens, DeFi, NFT, etc.)"* —— 复用是设计意图，不是意外。

### 2.2 影响边界（明确写入，避免过度声明）

- **已证实**：`handleMessage` 无条件可达；同参 N 次调用产生 N 条不可区分事件；合约无任何"已处理"状态。
- **已证实（旁及 I2）**：调用者可自选任意 `source`（含 `bytes32(0)`）并被原样 `emit`，接收方无期望值可比。
- **未证实、需消费方语境**：`PongEmitted` 是否被下游当作可信的跨链到达信号。这一点无法从本仓库判定，属**复用方责任**。
- **不涉及**：私钥/资金损失、桥协议本体缺陷、BEEFY/Merkle 伪造。桥在这条链路上未被攻击，也未被需要。

---

## 3. 漏洞位置（Location）

```
ping-receiver/contracts/ping-receiver.sol
  8:  contract PingReceiver is IMessageHandler {          ← 零状态变量：无 address、无 mapping
  9:      event PongEmitted(bytes32 sender);              ← 事件不含调用者、不含消息 ID
 11:      function handleMessage(bytes32 sender, bytes calldata) external override {
                                                            ↑ 无 modifier、无 msg.sender 断言
 12:          emit PongEmitted(sender);                   ← 原样落库调用者提供的值
 13:      }
```

配套定位：

| 位置 | 说明 |
|---|---|
| `ping-receiver.sol:8-13` | 全文件即全部逻辑；**无构造函数**，故无 `messageQueue` / `varaSource` 注入点 |
| `ping-receiver.sol:11` | 第二参数无名（`bytes calldata`）＝ payload 被显式丢弃，长度与内容均不受约束 |
| `relayer/src/config.ts:10` | `MESSAGE_QUEUE_PROXY_ADDRESS` 存在，但**从未跨信任边界传入合约**，两端无绑定 |
| `relayer/src/config.ts:7` | `CROSS_PING_PROGRAM_ID` 仅用于 Sails 订阅（`relayer/src/vara.ts:29`），不参与任何 `source` 断言 |
| `cross-ping/app/src/lib.rs:54` | 源端 `payload = exec::program_id()`（**常量**，同一程序每条消息完全相同）→ 无消息级唯一性 |

---

## 4. 根因分析（Root Cause）

### 4.1 结构性缺失：合约没有承载约束的存储

I1 需要至少一个不可变地址（谁可以调我），I3 需要至少一个可变集合（这条消息处理过没有）。**这两类状态槽在合约里都不存在**（`ping-receiver.sol:8-13` 无任何状态变量声明）。因此这不是"漏写了一行 `require`"，而是**合约的数据模型无法表达这两条约束**——任何补丁都必须先引入构造函数与 storage，属于结构性改造而非局部修补。

### 4.2 语义缺失：`payload` 被丢弃

`handleMessage` 的第二参数连名字都没有（`bytes calldata`），意味着合约主动放弃了唯一可能携带"消息唯一性"的输入。官方参考实现在同一签名下把 `payload` 当作 32 字节应用级 ID 并据此去重；本实现直接忽略。

### 4.3 决定性证据：`gasUsed` 恒定 + `storage` 全零

本地 PoC 连续 3 次以**完全相同的参数**调用，结果：

- 三次 `gasUsed` **均为 `24980`，一字节不差**；
- 三次调用后 `storage[0..3]` **全为 0**。

函数执行路径的 gas 完全恒定，说明**没有任何 SSTORE 发生**（一次冷 SSTORE 至少 +22100 gas，会立刻体现在 `gasUsed` 上）。这从执行层证明：合约在"处理一条消息"这个动作上，**没有写入任何状态**。

这条证据的价值高于"调用成功了"——它把"缺少防重放"从"读代码的推断"变成"执行轨迹的观测"，且**可反向用作回归测试**：修复后同一组重复调用必然出现 `gasUsed` 跳变与第二次 `revert`。

### 4.4 为什么桥的位置无法补救

官方 [Vara → Ethereum App Guide](https://wiki.vara.network/docs/vara-network/bridge/developer-guide-vara-eth) 明确：`MessageQueue` 只负责"校验叶子在已注册 root 中的包含性并派发"，并直接写下 **"Your application still decides which source actor and payload it accepts"**。即：来源与幂等的认证是**接收方义务**。桥不提供、也不应提供这层保护。

---

## 5. 攻击路径（Attack Path）

前提：攻击者只需能向以太坊发送交易（`AV:N/PR:N/UI:N`），无需任何角色、无需部署合约、无需桥、无需 relayer。

### 5.1 伪造路径（I1）

1. 从公开渠道取得 `PingReceiver` 地址（部署交易、README、区块浏览器均可）。
2. 构造任意 32 字节 `fakeSource`（可直接用 `bytes32(0)`）。
3. 直接发送交易 `handleMessage(fakeSource, <任意 bytes>)`。
4. 交易成功（`status = 1`），日志中出现 `PongEmitted(fakeSource)`。

结果：链上出现一条形态与"真实跨链 ping 到达"**完全一致**的事件，但 Vara 侧从未发生任何动作。

### 5.2 重放路径（I3）

5. 以**完全相同的参数**重复发送同一调用 N 次。
6. N 次全部成功，产生 N 条事件；事件内容、`topics`、`data` 逐字节相同。
7. 下游若按事件计数/按事件触发铸造，则同一逻辑消息被计用 N 次。

### 5.3 放大路径（模板复用语境）

8. 若该模板被改为 `if (event) _mint(...)` 或 `released[msg] = true; transfer(...)` 而未修正，则第 4 步 = 无限增发，第 5 步 = 重复释放。
9. 攻击者亦可组合：伪造 `fakeSource` 冒充任意"合法源程序"，使下游的来源白名单形同虚设（I2）。

### 5.4 最小复现（已在本地 Hardhat 网络实际执行，非示意）

```
attacker (Wallet.createRandom) → PingReceiver.handleMessage(forgedSource, 40-byte junk)
  tx.from  = 0xb5873ba1…c54a5      tx.to = 0x5FbDB2315…
  status   = 1                      gasUsed = 24980
  log      = PongEmitted(0xbd4be7e7…eaa2)   ← 与 forgedSource 逐字节相等
重复 3 次（同参）：3 个不同 txHash，3 次 status=1，distinct events = 1，storage 全 0
```

完整测试件：`ping-receiver/test/exploit.js`（5 用例，5 passing）。

---

## 6. 修复建议（Recommendation）

> 以下为修正思路与参考实现，**未在本仓库落地**（本审查不改动被测代码）。落地时需与源端 payload 语义同步修改，见 6.2 的注意事项。

### 6.1 参考实现（Solidity）

```solidity
// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

interface IMessageHandler {
    function handleMessage(bytes32 source, bytes calldata payload) external;
}

contract PingReceiver is IMessageHandler {
    // 【I1】两个不可变锚点，构造期注入，部署后不可篡改
    address public immutable messageQueue;   // 唯一允许的调用者（MessageQueue 代理）
    bytes32 public immutable varaSource;     // 唯一允许的源 actor（Vara program_id）

    // 【I3】应用层已处理集合
    mapping(bytes32 => bool) public received;

    event PongEmitted(bytes32 indexed sender, bytes32 indexed pingId);

    constructor(address queue, bytes32 source) {
        require(queue != address(0), "queue=0");
        require(source != bytes32(0), "source=0");
        messageQueue = queue;
        varaSource = source;
    }

    function handleMessage(bytes32 sender, bytes calldata payload) external override {
        // 【I1】调用者真实性
        require(msg.sender == messageQueue, "not the queue");
        // 【I2】源链身份绑定
        require(sender == varaSource, "wrong source");
        // 【I0/I3】payload 完整性 + 应用级 ID
        require(payload.length == 32, "bad payload length");
        bytes32 pingId = abi.decode(payload, (bytes32));
        require(pingId != bytes32(0), "pingId=0");
        // 【I3】幂等
        require(!received[pingId], "already received");

        received[pingId] = true;   // ← 首次出现 SSTORE：回归测试的观测点
        emit PongEmitted(sender, pingId);
    }
}
```

要点对照：

| 校验 | 对应不变式 | 缺少它的后果 |
|---|---|---|
| `msg.sender == messageQueue` | I1 | 任意 EOA 可伪造到达信号 |
| `sender == varaSource` | I2 | 任意 Vara 程序可冒充合法源 |
| `payload.length == 32` + `abi.decode` | I0 | 语义漂移，ID 不可解析 |
| `!received[pingId]` + 写入 | I3 | 同一逻辑消息被无限计用 |

### 6.2 落地注意事项（关键，否则修复会引入新缺陷）

1. **必须同步修改源端 payload 语义。** 当前 `cross-ping/app/src/lib.rs:54` 发送的 `payload = exec::program_id()` 是**常量**：同一程序的每条 ping 完全相同。若只改接收方而不同步改源端，`pingId` 恒等 ⇒ 第 2 条合法 ping 会被 `already received` 永久拒绝（把"可重放"换成"不可用"）。源端应改为发送**每条消息唯一的 32 字节 ID**（如由桥 nonce 派生，或程序内自增序号 + 随机数），官方指南亦明确 payload 应为"unique, nonzero ping ID"。
2. **`varaSource` 的取值必须是完整 32 字节 actor ID**（`h256`），不是 `H160`；注意源端 `H160` destination 与 `bytes32` source 是两种不同类型，勿混用。
3. **`messageQueue` 必须是代理（proxy）地址**，而非实现合约地址；升级代理后该值不变，故用 `immutable` 是安全的。
4. **部署脚本需同步改造**：`ping-receiver/scripts/deploy.js:5-7` 当前为无参部署，需改为 `deploy(queueAddr, sourceId)`。
5. **事件签名变更会影响下游索引器**：`PongEmitted(bytes32)` → `PongEmitted(bytes32,bytes32)`，需同步更新消费方与 ABI。
6. **`nonce` 与 `blockNumber` 仍不可信（I4，本报告未展开）**：修复接收方不解决中继层"哈希对上即采信 nonce"的耦合，见 `notes/M1-threatmodel.md` §2 I4。

### 6.3 修复后的回归验证（用同一 PoC 反向跑）

修复到位后，`test/exploit.js` 的期望应整体反转：

| 用例 | 现状 | 修复后期望 |
|---|---|---|
| I1 随机 EOA 直调 | `status = 1` + emit | **`revert`：`not the queue`** |
| I1b 双随机地址 | 均成功 | 均 `revert` |
| I3 同参 3 次（由 queue 地址发起） | 3 次成功、事件相同 | 第 1 次成功；**第 2、3 次 `revert`：`already received`** |
| I3 的 `gasUsed` | 三次恒为 `24980` | 首次明显升高（SSTORE），后续 `revert` |
| I2 伪造 source | 成功 | `revert`：`wrong source` |

即：**"`gasUsed` 恒定 + storage 全零"这一失效症状，在修复后必然消失**——这也是本发现最简洁的验收标准。

---

## 7. 证据附录（Evidence）

### 7.1 复现环境

| 项 | 值 |
|---|---|
| OS / Shell | Windows / PowerShell 6 |
| Node | `v22.22.3` |
| Hardhat | `2.24.3`（`@nomicfoundation/hardhat-ethers` 0.3.9、ethers 6.14.4） |
| 编译器 | solc `0.8.24`，evm target `paris` |
| 网络 | Hardhat 本地 in-process（**无任何链上广播**） |
| 被测源码哈希 | `ping-receiver.sol` = `ac067edb…51a499`（未修改） |
| 复现件哈希 | `test/exploit.js` = `d8c7ca74…30c81e2` |

### 7.2 运行方式

```powershell
cd 01-cross-ping/ping-receiver
npm install
npx hardhat test test/exploit.js
```

### 7.3 结果摘要（实测，两次独立执行一致）

```
5 passing (1s)

[I1]  attacker            = 0xb5873ba1…c54a5     （Wallet.createRandom，与部署者无关）
[I1]  tx.from / tx.to     = 0xb5873ba1…c54a5 / 0x5FbDB2315…
[I1]  gasUsed / block     = 24980 / 2              （真实收据，status = 1）
[I1]  forged source       = 0xbd4be7e7…eaa2
[I1]  emitted PongEmitted = 0xbd4be7e7…eaa2       ← 逐字节相等
[I1]  payload length      = 40 bytes               （无长度约束）
[I1b] 两个互不相关随机地址：both succeeded, events = 2
[I3]  identical input = 固定 (source, payload)；successful calls = 3
[I3]  tx hashes = 0x1951e754… / 0x80f0e582… / 0xe8f8349f…
[I3]  distinct events     = 1                      ← 完全可重放
[I3]  storage after 3x    = 全 0                   ← 无 received 集合
[I3b] payload variants    = 5，全部成功
[ABI] external functions  = handleMessage（唯一）；constructor args = 0
```

日志文件：[notes/M2-poc-run.log](notes/M2-poc-run.log)（sha256 `fae910db…ef5b20e`）。

### 7.4 误报排除（False-positive elimination）

| 质疑 | 排除依据 |
|---|---|
| "桥会限制调用者，EOA 不会被接受" | 官方文档明确应用层自行认证来源；且 PoC 路径**完全不经过桥**，直连接收合约 |
| "只是 `emit`，无实际危害" | 已在 §2 分级中如实区分：本项目 Medium、模板复用 High，未夸大为当前资产损失 |
| "事件没被观测到" | PoC 直接从交易收据解析 `logs`，`status = 1`，非 `eth_call` 模拟 |
| "是不是 Hardhat 的宽容行为" | `gasUsed = 24980` 来自真实交易收据；`storage` 用 `eth_getStorageAt` 直读，与框架无关 |
| "是不是测试写错了、调用了不存在的函数" | ABI 断言限定外部函数仅 `handleMessage`；只使用现有签名，无伪造接口 |

### 7.5 产物清单

| 文件 | 说明 | sha256 |
|---|---|---|
| [notes/M0-scope.md](notes/M0-scope.md) | 授权边界与范围收敛 | `19c3cdac…9f779910` |
| [notes/M1-threatmodel.md](notes/M1-threatmodel.md) | 威胁模型 + 7 条不变式 + 代码映射 | `895c75d6…bebaaee5e` |
| [notes/M2-poc.md](notes/M2-poc.md) | 可达性论证与复现说明 | `64b1d38a…df38fd8` |
| [notes/M2-poc-run.log](notes/M2-poc-run.log) | 原始运行日志 | `fae910db…ef5b20e` |
| [poc/exploit.js](poc/exploit.js) | PoC 测试件（5 用例） | `d8c7ca74…30c81e2` |
| [target/ping-receiver.sol](target/ping-receiver.sol) | 被测源码快照（commit `7e6378ba…`，逐字节未改动） | `ac067edb…51a499` |

> 打包说明：`notes/` 下四份工作底稿为**逐字节原样复制**，其正文中的相对路径（如 `ping-receiver/test/exploit.js`）指向审查当时的原始项目布局，属历史记录。上表所有路径均为作品集内的相对路径，可直接点击跳转。

---

## 8. 声明

本报告为**独立安全审查**（Independent Security Review）产物，基于公开代码的本地静态分析与本地 Hardhat 网络复现。它**不是**客户委托审计，**不构成**任何形式的安全担保（no warranty），也**不能**替代正式审计。所有结论均以文中列明的环境、源码哈希与前提假设为限；前提变化时结论需重新推导。详见 `disclosure_log.md`。
