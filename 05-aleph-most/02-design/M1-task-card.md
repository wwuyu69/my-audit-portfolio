# M1 任务卡 — 接口与资产清单、信任边界、威胁建模

- 项目：`most` 跨链桥（`05-aleph-most`）
- 阶段：M1（只读梳理，不写脚本、不跑攻击代码）
- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b` / tree `7d06b5159f51ce6dccf415201ed2e0b031c2078c`
- 记录人：审计员 A-05
- 状态：已交付，待委托人确认后进入 M2

---

## 1. 本阶段交付物

| 编号 | 交付物 | 位置 | 状态 |
|---|---|---|---|
| M1-D1 | 接口与资产清单（EVM 侧 / ink! 侧 / 链下三层入口表、跨链接口、资产账本、权限根） | `10-m1/interface-asset-inventory.md` | 完成 |
| M1-D2 | 信任边界与数据流（分区模型、Mermaid 总图 + 两条时序图、边界假设 B1–B12、链上/链下判定） | `10-m1/trust-boundaries.md` | 完成 |
| M1-D3 | STRIDE 威胁模型（S1–S9，含证据行号、后果、验证路径、组合关系图） | `10-m1/stride-threat-model.md` | 完成 |
| M1-D4 | 双轨测试矩阵（T1–T15，`_poc_` / `_holds_` 成对规划、优先级、依赖图） | `10-m1/M1-test-matrix.md` | 完成 |
| M1-D5 | 本任务卡（结论摘要 + Top 2 + M2 入口） | `10-m1/M1-task-card.md` | 完成 |
| M1-D6 | 环境准备记录（工具链、验证证据、遗留限制） | `10-m1/environment-ready.md`、`00-m0/evidence/env-verified.txt` | 完成 |

---

## 2. 核心架构结论

### 2.1 一个"四合约 × 双链"的对称桥，但对称只到接口层

桥的逻辑是"源链销毁/锁定 → 事件 → 链下转发 → 目标链铸造/释放"。EVM 侧（`AbstractMost` 派生）与 ink! 侧（`most` / `most-l2`）在接口签名、事件字段、阈值语义上高度对齐，但在**三个实现细节上不对称**：

| 维度 | EVM 侧 | ink! 侧 | 后果 |
|---|---|---|---|
| 委员会轮换 | 追加式写入，旧 id 永久保留（`AbstractMost.sol:120–142`） | 映射整体替换，旧成员失效（`most/lib.rs:1169–1174`） | **同产品两条链的撤销语义不同** |
| 请求哈希编码 | `abi.encodePacked`，160 B | SCALE LE，112 B（`shared/hash.rs:12–28`） | 两套方言各自本地重算，互不通用（设计上可接受，但增加链下实现出错面） |
| 管理员动作约束 | `setCommittee` 必须 `whenPaused` | `set_committee` 必须 `ensure_halted` | 一致 |

### 2.2 资产面：铸造权集中在"桥合约地址"，但该地址的所有者可改

- EVM：`WrappedToken.minterBurner` 单地址（`WrappedToken.sol:13`），owner 可 `setMinterBurner` 重定向（`50–52`）。
- ink!：`token.minter_burner` 单地址（`token/lib.rs:55`），owner 可改（`84–92`）。
- 桥合约本身由 UUPS（EVM）或 `set_code`（ink!）升级，**两条链的升级都不需要停机、不发事件、无时延**。
- 结论：供给守恒（wrapped 供应 ≤ 源链锁定）在代码层没有被任何上限或断言保护，完全依赖治理诚实 + 桥逻辑正确。

### 2.3 信任面：阈值机制存在，但在交付配置中不存在

合约支持 `committee + threshold`，但仓库内四套对外网络配置（`sepolia`、`evm_testnet`、`evm_mainnet`、`mainnet`）与三份 AZERO 环境（`mainnet`、`testnet`、`l2_mainnet`）全部为 **单成员 + 阈值 1**；只有本地 `dev.json` 与 Hardhat `development` 使用 3 成员 / 阈值 2。

### 2.4 链下面：幂等靠"链上只读 + Redis 两游标"，没有本地去重集合

- 无 request_hash 去重表；幂等依赖 `needs_signature` / `contract_signature_state` 只读预检。
- 两个方向的失败语义相反：`eth→azero` 失败整批重试（安全），`azero→eth` 单事件失败仍封块（会丢消息）。
- 游标无 TTL / 无 CAS / 无认证；azero 侧还有"内存推进 vs 持久封块"双轨。

---

## 3. Top 2 嫌疑点（进入 M2 最优先验证）

### 嫌疑点 A：EVM 侧委员会轮换不撤销 —— 历史成员永久保有放行权

**为什么排第一**：这是唯一一个**代码层面确定、无需外部条件、且直接导致无上限增发**的授权缺口；同时 ink! 侧的实现证明"正确做法"存在，说明这是实现遗漏而非有意设计。

**证据**：
- `_setCommittee` 仅写入不清理（`eth/contracts/AbstractMost.sol:128–138`）
- `setCommittee` 只自增 id（`367–374`）
- `receiveRequest` 用调用方传入的 `_committeeId` 判权限与阈值，从不与当前 `committeeId` 比较（`302`、`333`）
- 请求哈希含 `committeeId` 且 `requestNonce` 由调用方给定（`310–318`、`301`）⇒ 旧成员可自造全新请求
- 对照实现：`azero/contracts/most/lib.rs:1169–1174`

**M2 首步**：`_poc_/eth/T1_old_committee_still_valid.js`
1. 部署 `Most`（committee = [A]，threshold 1）、部署 `WrappedToken`（minter = Most）；
2. `pause` → `setCommittee([B])` → `unpause`；
3. A 以 `committeeId=0` 构造并提交 `receiveRequest`，金额记 `AMT`；
4. 断言 `WrappedToken.balanceOf(A) == AMT`、`processedRequests[hash] == true`。
**预期**：攻击成立。若成立，M4 修复建议为"`receiveRequest` 增加 `_committeeId == committeeId` 校验"或"轮换时清空旧条目"。

### 嫌疑点 B：单密钥即全桥 —— 阈值 1 + 签名口无认证 + 管理面无时延

**为什么排第二**：它不是单点代码缺陷，而是"配置 + 链下 + 治理"三者叠加的系统性塌缩；一旦第一条（A）被修复，这条仍是决定实际安全性的主要因素。它需要新的验证形态（配置断言 + 端到端单密钥复现），而不只是合约单测。

**证据**：
- 7 套对外配置全部 1/1：`eth/hardhat.config.js:112–122/141–150/168–177/195–200`、`azero/env/{mainnet,testnet,l2_mainnet}.json:3–7`
- `signer` 无对端认证、`chain_id` 由请求方指定：`relayer/signer/src/main.rs:73–74/97–114/164–174`
- dev 私钥进日志、脚本明文私钥：`relayer/relayer/src/main.rs:169–180`、`relayer/scripts/run_signer.sh:3–8`
- 管理面：`set_code` 不要求 halted（`most/lib.rs:714–719`）、`recover_*` 不要求 halted（`1213–1239`）、`setFlatFee` 无上限（`most-l2/lib.rs:573–580`）

**M2 首步**：`_holds_/config/T2_single_key_threshold.ps1`（纯解析断言，零链上依赖）+ `_poc_/relayer/T5_signer_no_auth/`（本机 vsock 复现"外人取得合法签名"）。
**预期**：配置断言在 `mainnet`/`testnet`/`l2_mainnet`/`sepolia` 四类配置上失败（说明 1/1 是当前交付态）；signer 侧攻击成立。

**两者关系**：A 决定"即使密钥全部安全，历史密钥仍可作恶"；B 决定"当前密钥泄露即全桥失守"。修复顺序应 A 先行（代码），B 属治理与部署基线（流程）。

---

## 4. 次级候选（M2 备选，若 Top 2 提前收口则顺位）

| 候选 | 定级 | 触发条件 | 对应用例 |
|---|---|---|---|
| 入站请求无 `destToken ∈ supportedPairs` 校验 | High | 需委员会配合 | T3 |
| `azero→eth` 单事件失败仍封块 ⇒ 消息永久丢失 | High | 无需密钥 | T6 |
| `TransferLimit` 是下限 + `try/catch` fail-open | Medium-High | 无需密钥（触发条件为价格源异常） | T9/T10 |
| `MostL2` swap 失败退回 bazero（资产种类错配） | Medium-High | 池子异常 | T12 |

---

## 5. 环境准备（G1–G3 处理结果）

| 缺口 | 处理 | 结果 |
|---|---|---|
| G1 Rust | 安装 `nightly-2024-04-28`（+`rustfmt`/`clippy`/`rust-src`），目标 `wasm32-unknown-unknown` 与 `x86_64-pc-windows-gnu` | **已解决**：`rustc 1.79.0-nightly`、`cargo 1.79.0-nightly`；wasm 编译通道实测通过（241 B 探针） |
| G1b 宿主链接器 | 目标 `x86_64-pc-windows-gnu` 已装；MSVC 缺失 | **部分**：wasm 通道不受影响；宿主侧 `cargo test` 需补 mingw-w64（或 VS Build Tools），不影响 Top 2 验证 |
| G2 Node | 安装便携版 `20.6.0`（`npm 9.8.1`） | **已解决**，与 `.tool-versions` 声明一致 |
| G3 Docker | 本机无 Docker | **未解决**：本地链编排不可用；M2 的 EVM PoC 使用 Hardhat Network（无需 Docker），ink! 侧使用 `drink!`（无需 Docker），故不阻塞主线；涉及 `devnet-*` 编排的端到端复现需另定方案 |

环境启用方式：`. .\tools\env.ps1`（脚本位于 `tools/`，只写本地 env，不改系统 PATH）。验证证据：`00-m0/evidence/env-verified.txt`。

**已知限制**：宿主侧 Rust 单测若使用 MSVC 目标会失败，M2 阶段 relayer 单测统一走 `x86_64-pc-windows-gnu`。

---

## 6. M2 入口条件

1. 委托人确认 M1 结论与 Top 2 排序。
2. `test/_poc_/` 与 `test/_holds_/` 目录按组件分子目录（`eth/`、`azero/`、`relayer/`、`config/`）。
3. 所有用例以 `T<编号>_<短名>` 命名，与 `M1-test-matrix.md` 一一对应。
4. 基线保持不变；如需变更，按 `00-m0/baseline-lock.md` 第 7 节记录。

## 7. 签署

- 委托人确认：待确认
- 记录人：审计员 A-05
- 记录时间：2026-12-05
