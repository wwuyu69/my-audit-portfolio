# Independent Security Review — 01-cross-ping

> **免责声明（Disclaimer）**
>
> 这个作品集是一次**本地独立安全审查**（Independent Security Review）的产物：由独立审查者在自身环境中，基于公开源代码做静态分析与本地 Hardhat 网络复现。
>
> - **不是客户委托审计**（not a commissioned audit）：未与项目方建立任何委托、雇佣、披露或保密关系。
> - **不构成安全担保**（no warranty, express or implied）：不担保被测项目安全，也不能替代正式审计。
> - **未对任何已部署的真实链上实例发起攻击**：全程未连接公共 RPC，未广播任何交易，未使用任何真实私钥；所有 PoC 均运行于本地临时链。
> - **未向项目方报告任何发现**：该项目不存在 `SECURITY.md` 或任何披露渠道（详见 `disclosure_log.md` §1–§2）。
> - 结论仅以文中列明的源码哈希、执行环境与前提假设为限；前提变化时结论需重新推导。

| 项 | 值 |
|---|---|
| 项目 | `01-cross-ping`（Vara ↔ Ethereum Cross-Chain Ping） |
| 上游仓库 | `https://github.com/gear-foundation/vara-eth-cross-ping`（分支 `main`） |
| 审查快照 commit | `7e6378ba65a3fe17898922fa97d626e9b0eb0a71`（`main`，提交日期 2025-09-04） |
| 发现编号 | IR-01-cross-ping-001 |
| 评级 | **High**（模板复用语境；本项目自身形态为 Medium，见 `findings.md` §2） |
| 关联不变式 | I1（调用者真实性）、I3（应用层幂等） |
| 结果 | 已本地复现，`5 passing`，证据充分 |
| 日期 | 2026-12-03 |

---

## 1. 项目简介

`01-cross-ping` 是一个极简的跨链示例应用，演示 **Vara → Ethereum** 的单向消息投递（Ping → Pong），由三个组件构成：

| 组件 | 语言 | 角色 |
|---|---|---|
| `cross-ping/` | Rust（`no_std` / wasm） | 源端程序：调用内置桥 actor 发送 `SendEthMessage`，成功后 `emit PingSent{nonce, message_hash}` |
| `relayer/` | TypeScript | 无许可中继：订阅 `PingSent` 与 `gearEthBridge::MessageQueued`，将 `(nonce, blockNumber, messageHash)` 交给 `@gear-js/bridge` 投递到以太坊 |
| `ping-receiver/` | Solidity | 目的端合约：实现 `handleMessage(bytes32,bytes)`，收到消息后 `emit PongEmitted(sender)` |

审查的信任链：**Vara 程序 → 桥（BEEFY + MessageQueue，外部信任假设）→ relayer → PingReceiver**。其中桥协议本体不在本仓库，被划为外部信任假设；Rust 程序按约定当作黑盒，仅用于确定跨链语义（payload 为 32 字节）。

**关键规范基准**：Vara 官方 [Vara → Ethereum App Guide](https://wiki.vara.network/docs/vara-network/bridge/developer-guide-vara-eth) 明确，`MessageQueue` 只负责校验消息在已注册 Merkle root 中的包含性并派发，**"Your application still decides which source actor and payload it accepts"**。即：来源认证与幂等是**接收方的义务**，桥不提供、也不应提供。

---

## 2. 结论摘要

核心结论只有一句：**`PingReceiver.handleMessage` 既不知道"谁可以调我"，也不记得"这条消息我处理过"**，而这两件事恰恰是官方要求由应用层自己承担的唯一职责。

### 2.1 I1 — 调用者真实性缺失（High）

`ping-receiver/contracts/ping-receiver.sol:11` 是 `external` 且**无 modifier、无 `msg.sender` 断言**；合约 `:8-13` **零状态变量**，也没有构造函数，因此连"期望的 MessageQueue 代理地址"这个锚点都无处存放。

实测：任意 `Wallet.createRandom()` 生成的 EOA（与部署者无关，仅注入 gas）直接调用 `handleMessage(任意32字节, 任意bytes)` → `status = 1`，`gasUsed = 24980`，日志中出现 `PongEmitted`，其 `sender` 与调用者自选值**逐字节相等**。

### 2.2 I3 — 应用层防重放缺失（High）

同一参数连续调用 3 次：3 个不同 txHash、3 次 `status = 1`、**`distinct events = 1`**（三条事件在字节层面不可区分）；调用后 `storage[0..3]` **仍全为 0**。

### 2.3 根因（比"漏了一行 require"更本质）

根因比"漏了一行 `require`"更深一层：**合约的数据模型装不下这两条约束**，既没有不可变地址槽，也没有已处理集合。决定性证据来自执行层，三次重复调用的 `gasUsed` **恒为 `24980`，一字节不差**，说明执行路径上**没有发生任何 SSTORE**。这个症状同时可以反过来当验收标准：修好之后 `gasUsed` 必然跳变，第二次调用必然 `revert`。

### 2.4 影响边界（不夸大）

- 本项目当前形态**只 emit 一个事件**，无资产、无状态，因此实际影响是"事件真实性"这一**信号完整性**被破坏（Medium）。
- 但该仓库自我定位为 reference example，README 明示可用于 *"more advanced cross-chain applications (tokens, DeFi, NFT, etc.)"*。若此模板被用作铸造/释放的触发条件，伪造与重放即等于**无限增发 / 重复释放**（High）。
- 未证实、需消费方语境判断的部分已在 `findings.md` §2.2 显式标出。

---

## 3. 证据包阅读顺序

建议按以下顺序阅读（从结论到证据，再到可执行复现）：

| # | 文件 | 读什么 |
|---|---|---|
| 1 | `README.md`（你正在读的这页） | 免责声明、结论摘要、目录结构 |
| 2 | [`findings.md`](findings.md) | 完整发现报告：评级理由 → 位置 → 根因 → 攻击路径 → 修复建议 → 证据附录 |
| 3 | [`notes/M0-scope.md`](notes/M0-scope.md) | **范围是怎么收敛的**：为什么 Rust 只当黑盒、为什么桥只能作信任假设、为什么排除一切链上主动测试 |
| 4 | [`notes/M1-threatmodel.md`](notes/M1-threatmodel.md) | **I1/I3 是怎么被推导出来的**：对手能力假设 → 7 条不变式（I0–I7）→ 每条不变式的代码映射与三态判定 |
| 5 | [`notes/M2-poc.md`](notes/M2-poc.md) + [`notes/M2-poc-run.log`](notes/M2-poc-run.log) | **可达性论证与原始日志**：为什么"缺失"不是理论问题，以及 `gasUsed` 恒定 / `storage` 全零是怎么被发现并用作证据的 |
| 6 | [`target/ping-receiver.sol`](target/ping-receiver.sol) | 被审计源码快照（14 行）。先看这 14 行，再读 PoC，会发现"缺失"一眼可见：零状态变量、无 `msg.sender` 断言 |
| 7 | [`poc/exploit.js`](poc/exploit.js) | 可执行复现件（5 个用例），对照 `findings.md` §7.3 的结果摘要阅读 |
| 8 | [`disclosure_log.md`](disclosure_log.md) | 披露政策核查（无 `SECURITY.md`）、未报告声明、未攻击声明、性质声明、时间线、署名与修订记录。修订前原文（保留"不公开披露"表述）见 [`notes/disclosure_log.original-2026-12-03.md`](notes/disclosure_log.original-2026-12-03.md) |

### 3.1 为什么第 3–5 步不能跳过

> **阅读推导过程比结果更重要。**

结论其实只有一句话：*这个合约既不知道谁能调它，也不记得自己处理过什么*。这句话本身无法被"相信"，只能被"复算"。四份工作底稿承担的正是这件事：

- **M0** 决定了结论的**边界**，哪些话我有资格说、哪些必须标注为信任假设。跳过它，报告里的每个判断都会显得像断言。
- **M1** 是**从威胁模型到不变式**的那一步：I1/I3 不是我挑出来的词，而是"对手能发任意交易"这一前提推出来的必然要求。没有这一步，"缺少鉴权"只是 Code Review 的措辞；有了这一步，它才是可被证伪的安全命题。
- **M2** 是**从不变式到证据**的那一步：`gasUsed` 三次恒为 `24980` 这条观察，把"没写状态"从读代码的推断升级为执行轨迹的观测，并且顺带给出修复后的验收标准。

也就是说：`findings.md` 是**主张**，`notes/` 是**主张的推导链**，`poc/` 是**推导链的可执行验证**。三者缺任何一环，这份作品集都只是"一个看起来像审计的文档"。

### 3.2 目录树

```
my-audit-portfolio/01-cross-ping/
├── README.md              ← 本索引页（免责声明 + 结论摘要 + 阅读顺序）
├── findings.md            ← 核心发现报告 IR-01-cross-ping-001（[High] I1/I3）
├── disclosure_log.md      ← 负责任披露日志（无披露渠道 / 未报告 / 未攻击 / 非委托）
├── notes/                 ← 推导过程与沟通留档
│   ├── M0-scope.md        ← 授权边界与范围收敛
│   ├── M1-threatmodel.md  ← 威胁模型 + 7 条不变式 + 代码映射
│   ├── M2-poc.md          ← 可达性论证与本地复现说明
│   ├── M2-poc-run.log     ← PoC 原始运行日志
│   ├── disclosure_log.original-2026-12-03.md  ← 披露日志修订前原文（含署名）
│   ├── upstream-communication-draft.md        ← 建议上游增设 SECURITY.md 的 issue 草稿（未发送）
│   └── PROVENANCE.md                          ← 唯一权威哈希清单（13 个文件 + 复核命令）
├── poc/
│   └── exploit.js         ← Hardhat PoC（5 用例，5 passing）
└── target/
    └── ping-receiver.sol  ← 被审计源码快照（仅此一个文件，逐字节未改动）
```

> 关于 `notes/disclosure_log.original-2026-12-03.md`：这是一份历史快照，保留了修订前的措辞和当时的路径写法（`./01-cross-ping/`）。为保持审计轨迹的真实性，我没有对它做任何改动，也没有跟随后续的路径归一化。

### 3.3 关于 `target/` 目录（范围声明）

> **该目录仅包含被审计源码的快照（commit `7e6378ba65a3fe17898922fa97d626e9b0eb0a71`），仅供对照复现，非项目完整代码。**

- 只收录一个文件：`ping-receiver.sol`（382 字节，sha256 `ac067edb…51a499`），即本次全部结论的唯一被测对象。
- 与上游 commit `7e6378ba…` 逐字节一致，**未做任何修改**（未加注释、未改格式、未打补丁）；`findings.md` §6 的修复参考实现仅存在于报告中，**未落地到该快照**。
- 快照的完整性来源：本地副本的 `.git/refs/heads/main` = `7e6378ba…`，`.git/logs/HEAD` 无后续提交记录（仅有单条 `clone` 记录），且 GitHub API `commits/main` 返回同一 sha，三者互证"审查对象 = 该 commit 的原始文件"。
- 本项目其余组件（`cross-ping/` Rust 程序、`relayer/` TypeScript、`hardhat.config.js`、部署脚本、依赖树）**均未收录**：它们在 M0 即被划为黑盒或排除项，收录会造成"审查覆盖了全部代码"的误读。
- 该快照不可直接部署（缺少配套部署脚本与构造参数设计），也不应用于任何生产环境。

---

## 4. 如何复跑 PoC

`poc/exploit.js` 依赖 Hardhat 运行时与被测合约的编译产物，因此**必须放回项目内执行**（不能在本目录直接跑）：

```powershell
# 1. 进入被测项目（含 hardhat.config.js 与 contracts/）
cd 01-cross-ping\ping-receiver

# 2. 安装依赖（首次约 233 个包）
npm install

# 3. 把 PoC 放入测试目录
Copy-Item ..\..\my-audit-portfolio\01-cross-ping\poc\exploit.js .\test\exploit.js -Force

# 4. 编译并执行
npx hardhat test test/exploit.js
```

预期输出：`5 passing`。判定要点：`emitted PongEmitted` 与 `forged source` 逐字节相等、`distinct events = 1`、`storage after 3x = 全 0`、`gasUsed` 三次恒为 `24980`。

**先验证被测文件与快照一致**（跑之前做，避免"跑的不是被审计的那份代码"）：

```powershell
# 两个哈希必须相同，且等于 ac067edb…51a499
(Get-FileHash .\contracts\ping-receiver.sol -Algorithm SHA256).Hash
(Get-FileHash ..\..\my-audit-portfolio\01-cross-ping\target\ping-receiver.sol -Algorithm SHA256).Hash
```

### 4.1 复现环境

| 项 | 值 |
|---|---|
| OS / Shell | Windows / PowerShell |
| Node | `v22.22.3` |
| Hardhat | `2.24.3`（`@nomicfoundation/hardhat-ethers` 0.3.9、ethers 6.14.4） |
| 编译器 | solc `0.8.24`，evm target `paris` |
| 网络 | Hardhat 本地 in-process（**无链上广播**） |

---

## 5. 交付件校验

哈希清单只有一份权威来源：[`notes/PROVENANCE.md`](notes/PROVENANCE.md)。它记录了每个文件的 blob SHA1 与 SHA256，并给出复核命令。这里不再重复抄一遍哈希，因为同一组数字写在两个地方，迟早会对不上。

| 文件 | 用途 |
|---|---|
| [`notes/PROVENANCE.md`](notes/PROVENANCE.md) | **唯一权威哈希清单**（13 个文件 + 复核命令） |
| [`findings.md`](findings.md) | 核心发现报告 |
| [`disclosure_log.md`](disclosure_log.md) | 披露日志 |
| [`notes/M0-scope.md`](notes/M0-scope.md)、[`M1-threatmodel.md`](notes/M1-threatmodel.md)、[`M2-poc.md`](notes/M2-poc.md)、[`M2-poc-run.log`](notes/M2-poc-run.log) | 推导过程与原始日志 |
| [`notes/disclosure_log.original-2026-12-03.md`](notes/disclosure_log.original-2026-12-03.md) | 修订前原文快照（含署名） |
| [`poc/exploit.js`](poc/exploit.js) | PoC 测试件 |
| [`target/ping-receiver.sol`](target/ping-receiver.sol) | 被审计源码快照（上游 commit `7e6378ba`） |

`poc/exploit.js` 与项目里的 `ping-receiver/test/exploit.js` 是同一份文件，可以直接复跑。
