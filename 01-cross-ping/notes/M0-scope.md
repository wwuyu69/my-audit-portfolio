# M0 — 授权边界与范围收敛

- 项目：`01-cross-ping`（Vara ↔ Ethereum Cross-Chain Ping）
- 审查类型：公开代码独立安全审查（Independent Security Review），**非客户委托审计**
- 本地路径：`D:\2024\2026ym\DSH\sj\01-cross-ping`
- 上游来源：`https://github.com/gear-foundation/vara-eth-cross-ping`（`.git/config` → `remote.origin.url`），默认分支 `main`
- 快照状态：工作副本无 `node_modules` / `target` / `dist` / `artifacts`，判定为未构建的原始克隆；`git` CLI 在本机不可用，`git status` 未能执行，快照一致性以文件树 + 逐文件哈希代替
- 记录时间：2026-12-03

---

## 1. 披露政策检查（结论：不存在）

| 检查项 | 位置 | 结果 |
|---|---|---|
| `SECURITY.md` | 仓库根 / 三个子项目 / `.github/` | 未发现 |
| `SECURITY.txt` / `DISCLOSURE*` | 全树递归 | 未发现 |
| GitHub 社区健康档案 `security_policy` | `api.github.com/repos/.../community/profile` | 空（`health_percentage: 25`） |
| `LICENSE` | 仓库根 | 未发现（社区档案 `license` 为空） |
| CI / 工作流 | `.github/workflows` | 未发现 |
| 已提交密钥 | `.env` / `*.pem` / `*.p12` / key 类文件 | 未发现（`PRIVATE_KEY`、`RPC_URL` 仅从环境变量读取） |

**边界结论（硬约束，贯穿 M0–M3）**

1. 无漏洞披露政策 ⇒ 本项目**仅限本地静态学习型审查**，不进入协调披露流程。
2. 不得对任何已部署实例发起主动测试（README 指向的 Holesky/Hoodi 部署、示例地址 `0x60430248…`/`0x602Da93e…`、`reth-rpc.gear-tech.io`、`testnet.vara.network` 全部视为**只读参考**，不发交易、不扫端口、不做 fuzz）。
3. 产出物只留在本地证据包中；不公开披露、不提交 PR、不联系维护者、不上报漏洞平台。
4. 因此本次审查的产出定位是：**可验证的代码级证据 + 明确标注的前提假设**，而非"已确认可利用漏洞"。

---

## 2. 项目结构与核心文件清单

### 2.1 结构（仅列非构建产物）

```
01-cross-ping/
├─ README.MD                      运行顺序 / 组件说明
├─ cross-ping/                    Vara 侧 Rust 程序（源端）
│  ├─ app/src/lib.rs              送信逻辑：SendEthMessage + PingSent 事件
│  ├─ client/src/lib.rs           生成客户端（脚手架）
│  ├─ src/lib.rs                  wasm 入口 re-export
│  ├─ tests/gtest.rs              gtest 单测（send_ping_works）
│  ├─ build.rs / Cargo.toml / Cargo.lock / rust-toolchain.toml
├─ relayer/                       TypeScript 中继（搬运端）
│  └─ src/{main,vara,ethereum,config,types}.ts
└─ ping-receiver/                 Solidity 接收合约（目的端）
   ├─ contracts/ping-receiver.sol
   ├─ scripts/deploy.js
   └─ hardhat.config.js / package.json
```

### 2.2 跨链消息验证 / 状态转移相关文件

| 优先级 | 文件 | 行数 | SHA256(前16) | 在信任链中的角色 |
|---|---|---|---|---|
| **A1** | `ping-receiver/contracts/ping-receiver.sol` | 14 | `ac067edbc65ec784` | 链上唯一落点。自定义 `IMessageHandler.handleMessage(bytes32 source, bytes calldata)`，无访问控制，直接 `emit PongEmitted(sender)`；`payload` 被丢弃。全部状态转移语义在这 14 行内 |
| **A2** | `relayer/src/vara.ts` | 85 | `8ad8025070f864e7` | 消息身份绑定与去重的实际实现：`pending: Map<hash, nonce>` 与 `earlyBridgeEvents: Map<hash, blockNumber>` 双表关联 `PingSent.message_hash` ↔ `gearEthBridge::MessageQueued`，跨块乱序竞态在此处理 |
| **A3** | `relayer/src/main.ts` | 41 | `75cab504db5640ee` | 编排层：把 `{nonce, blockNumber, messageHash}` 原样交给 `relayVaraToEth`；无独立校验，信任 `@gear-js/bridge` |
| **A4** | `relayer/src/config.ts` | 38 | `6f8e197d2e4910d0` | 环境变量入口 + **内联 IDL**（`PingSent{ nonce: opt u64, message_hash: h256 }`）。此 IDL 是"链上事件结构 = relayer 解析结构"的契约来源 |
| **A5** | `relayer/src/ethereum.ts` | 17 | `218f325b7f8a7a92` | 私钥装载（`privateKeyToAccount(PRIVATE_KEY)`，无格式/存在性校验）+ viem 客户端，链固定 `hoodi` |
| **B1** | `relayer/src/types.ts` | 5 | `195bd3356bf3971f` | `PingSentEvent` 类型 |
| **B2** | `ping-receiver/scripts/deploy.js` | 11 | `031c2baf165d4616` | 无参部署，合约无 owner/初始化 |
| **B3** | `ping-receiver/hardhat.config.js` | 14 | `59b354988bfa68a4` | `solc 0.8.24`，`hoodi` 网络，私钥 `0x` 前缀兜底 |
| **C1** | `cross-ping/app/src/lib.rs` | 97 | `0421d0946ed6609b` | 源端语义参考：`payload = exec::program_id()`（32 字节）、`SendEthMessage{destination, payload}`、回执 `EthMessageQueued{nonce, hash}` → `PingSent`。`static mut STATE` + 构建脚本，仅作规范对照 |
| **C2** | `cross-ping/tests/gtest.rs` | 33 | `c246e5bafad52c69` | 源端唯一测试，`FAKE_DEST = H160([0x11;20])`，仅验证不 panic |

### 2.3 信任边界图（M0 版，只标边界不判定）

```
[Vara 程序 cross-ping] --(builtin bridge actor f2816ced…, 桥 pallet)--> [gearEthBridge 事件]
        │  payload = program_id (32B)                                      │
        │                                                                  ▼
        │                                                    [relayer: vara.ts 双表关联]
        │                                                                  │ {nonce, blockNumber, hash}
        │                                                                  ▼
        │                                                    [@gear-js/bridge relayVaraToEth]
        │                                                                  │  Merkle proof → MessageQueue proxy
        ▼                                                                  ▼
  (源端语义)                                          [PingReceiver.handleMessage] ── emit PongEmitted
        ▲                                                                  ▲
        └──────────── 桥协议本体：pallet + MessageQueue/RelayerProxy 合约 + proof 校验 —— 不在本仓库
```

---

## 3. 本次审查范围建议

### 3.1 深度审查（In-Scope, Deep）— 逐行 + 可达性论证

1. `ping-receiver/contracts/ping-receiver.sol` —— 100% 覆盖：接口签名与桥官方接口的一致性、`handleMessage` 的可达调用者集合、`source` 语义与 `PongEmitted` 的数据完整性、`payload` 丢弃带来的语义缺口、事件与"已处理"状态的缺失。
2. `relayer/src/vara.ts` + `main.ts` + `types.ts` —— 关联状态机的不变式：hash↔nonce 绑定是否唯一、双表竞态与内存生命周期、乱序/重放/漏配时是否会驱动错误投递参数、`PingSent.nonce` 为 `Option` 时的 `None` 分支（`BigInt(data.nonce)`）。
3. `relayer/src/config.ts` + `ethereum.ts` —— 配置契约与密钥处理：环境变量缺失时的失败模式（`as string` 断言、无校验）、内联 IDL 与实际链上 ABI 的一致性、私钥落盘/日志泄漏面。
4. `ping-receiver/hardhat.config.js` + `scripts/deploy.js` —— 部署面：无参部署、网络与私钥兜底逻辑、部署后可变性（无 owner 意味着无需权限假设，需明确记录）。

### 3.2 只读参考（In-Scope, Read-Only）— 不作为缺陷判定对象

- `cross-ping/app/src/lib.rs`：**仅用于确定跨链语义规范**——payload 的 32 字节含义、`nonce` 类型、事件字段顺序。不对 Rust 侧提缺陷。
- `cross-ping/tests/gtest.rs`、`client/`、`src/lib.rs`、`build.rs`、`Cargo.*`：仅作构建/测试能力评估。

### 3.3 明确排除（Out-of-Scope）

| 排除对象 | 理由 |
|---|---|
| Rust 程序底层实现（`no_std`、`static mut STATE`、wasm 构建、`build.rs`、依赖树与 `Cargo.lock` 供应链） | 按约定**当作黑盒**：只从其 IDL/事件结构反推语义，不审内存安全、不审 wasm 膨胀、不做依赖 CVE 匹配 |
| 桥协议本体：`gearEthBridge` pallet、builtin bridge actor、`MessageQueue` 代理合约、`RelayerProxy` 合约、Merkle proof 生成与校验 | 不在本仓库、无源码可读；其正确性是**外部信任假设**，只能作为前提声明 |
| 第三方库：`@gear-js/bridge`、`@gear-js/api`、`@polkadot/api`、`sails-js`、`sails-js-parser`、`viem`、`hardhat`、`ethers`、`dotenv` | 供应链与库内部缺陷不在本项目交付面内；仅评估**调用方式**是否安全（如参数是否被正确约束） |
| 网络/共识/RPC 提供方：`testnet.vara.network`、`reth-rpc.gear-tech.io`、Hoodi/Holesky 测试网 | 基础设施，非代码 |
| 任何已部署实例的主动测试、链上交互、gas/DoS 实测 | 无披露政策 ⇒ 仅本地静态审查（见 §1） |
| 密钥管理运营面（私钥托管、HSM、轮换流程） | 代码中只有 `process.env.PRIVATE_KEY`，无运营上下文可审 |

### 3.4 证据与复现规则（M0 即生效）

- 每条结论必须给 `文件:行号` + 触发路径 + 前提假设；无前提假设的结论降级为"观察"。
- 复现只在本地离线环境：`hardhat` 本地网络 + 手写单测，或纯静态推演；不产生对公共链的交易。
- 缺陷分级需先声明"信任模型假设"（尤其是"桥是可信的、`handleMessage` 只被 MessageQueue 调用"这一条），假设不成立时结论需重新推导。
- 原始文件与派生笔记分离：派生物只写入 `_review/01-cross-ping/`。

### 3.5 M1 承接（不在此判定，仅登记待验项）

- 威胁模型：对手能力假设（能否直接调 `handleMessage`、能否伪造 `PingSent`、能否操纵 relayer 内存状态、能否重放已投递消息）。
- 不变式候选：I1 消息来源真实性；I2 `source` ↔ 源端 `program_id` 绑定；I3 单次投递/幂等；I4 `nonce` ↔ `blockNumber` 关联正确性；I5 事件可观测性足以重建状态；I6 配置/密钥缺失时的失败是安全失败（fail-closed）。
- 需与桥官方接口文档对照的一处契约差异（登记项，非结论）：合约实现的是自定义 `IMessageHandler`，而 `ping-receiver/README.md:9` 表述为"standard IMessageQueueReceiver interface"——签名一致性属 M1 首要核对对象。
