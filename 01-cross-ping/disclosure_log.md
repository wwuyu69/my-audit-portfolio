# 负责任披露日志 — 01-cross-ping

| 项 | 值 |
|---|---|
| 项目 | `01-cross-ping`（Vara ↔ Ethereum Cross-Chain Ping） |
| 上游仓库 | `https://github.com/gear-foundation/vara-eth-cross-ping`（分支 `main`） |
| 本地审查副本 | `D:\2024\2026ym\DSH\sj\01-cross-ping` |
| 审查性质 | 公开代码独立安全审查（Independent Security Review） |
| 发现编号 | IR-01-cross-ping-001（`[High]` 缺少调用者鉴权与防重放机制，I1/I3） |
| 日志建立日期 | 2026-12-03 |
| 日志维护人 | 独立审查者（本地执行，非项目方成员） |

---

## 1. 披露政策核查记录

### 1.1 核查结论

**该项目（`01-cross-ping`）不存在 `SECURITY.md`，也不存在任何漏洞披露政策或安全联系渠道。**

### 1.2 核查方法与原始结果

| 检查项 | 检查位置 | 结果 |
|---|---|---|
| `SECURITY.md` | 仓库根、`cross-ping/`、`relayer/`、`ping-receiver/`、`.github/` 全树递归 | 未发现 |
| `SECURITY.txt` / `DISCLOSURE*` / `*.md` 中的安全策略 | 全树递归（4 个 md 均为 README） | 未发现 |
| GitHub 社区健康档案（`security_policy` 字段） | `GET /repos/gear-foundation/vara-eth-cross-ping/community/profile` | 字段为空；`health_percentage = 25` |
| `LICENSE` | 仓库根 + 社区档案 `license` 字段 | 未发现 / 为空 |
| CI 与安全扫描工作流 | `.github/workflows` | 未发现 |
| 仓库根目录清单 | `GET /repos/.../contents/` | 仅 `.gitignore`、`README.MD`、`cross-ping/`、`ping-receiver/`、`relayer/` |
| 已提交密钥 | `.env`、`*.pem`、`*.p12`、key 类文件 | 未发现（`PRIVATE_KEY`、`RPC_URL` 仅从环境变量读取） |

### 1.3 由此产生的行为约束（自我约束，已全程遵守）

1. 无披露渠道 ⇒ 本次审查**不进入协调披露（coordinated disclosure）流程**。
2. 审查降级为**纯本地、静态、以学习与证据产出为目的**的独立审查。
3. 本项目作为公开练习代码，未包含官方披露渠道。本次漏洞细节仅在个人作品集（GitHub）中做脱敏公开，作为技术能力证明，承诺不用于任何真实链上攻击。
4. 产出物（脱敏后）留存于本地证据包并在个人作品集中发布；**不**提交至上游仓库、**不**以任何形式向第三方分发。

> **修订记录（2026-12-03）**：第 3、4 条原表述为"不公开披露漏洞细节…"与"产出物仅留存于本地证据包，不对外分发"。作出以个人作品集公开的决定后，两条相应修订以保证自洽；修订前的完整原文（已署名）归档于 [`notes/disclosure_log.original-2026-12-03.md`](notes/disclosure_log.original-2026-12-03.md)，不做删除或覆盖。

---

## 2. 未报告声明

**截至本日志最后更新，本发现（IR-01-cross-ping-001）未向项目方、上游维护者（`gear-foundation` / Gear Technologies）或任何第三方私下报告。** 漏洞细节仅在个人作品集中做脱敏公开（依据 §1.3 第 3 条），未提交至上游仓库、未联系维护者、未上报任何漏洞平台。

原因：项目未提供任何漏洞披露政策、安全联系邮箱或 `SECURITY.md`，因而不存在可被认定为"授权报告渠道"的接收方。在缺少披露政策的情况下主动联系，其接收方、处理流程与保密预期均不可确定，故选择**不向项目方报告**；证据与推导过程留在个人作品集中公开留档。

**条件性例外**：若未来出现以下任一情形，本日志将追加记录并按相应方式处理：

- 上游新增 `SECURITY.md` 或公开披露渠道 → 重新评估是否可发起私下报告（仅提交最小复现与修复建议，不再扩散）。
- 维护者主动联系并建立沟通 → 在对方确认的范围内提供证据包。
- 该代码被观测到部署于持有真实资产的合约 → 立即停止任何进一步本地验证，并重新评估是否需要升级处理。

**补充说明**：本审查者曾起草建议上游增加 SECURITY.md 的沟通文本，保存于 notes/ 目录（[`notes/upstream-communication-draft.md`](notes/upstream-communication-draft.md)）。综合评估后，决定暂不前往上游仓库打扰维护者。

---

## 3. 测试范围与"未攻击"声明

### 3.1 声明

**本次审查仅为本地静态分析与本地测试网 PoC，未针对任何已部署的真实链上实例发起攻击，未产生任何链上广播。**

### 3.2 具体界定

| 维度 | 实际情况 |
|---|---|
| 执行环境 | Hardhat 本地 in-process 网络（`hardhat` network，临时内存链，随进程销毁） |
| 交易广播 | **无**。所有交易仅在本地临时链内执行，未连接任何公共 RPC |
| 网络访问 | 仅访问 GitHub API / 官方文档站点用于核查披露政策与接口规范；**未连接** Vara 或 Ethereum 的任何 RPC 节点 |
| 目标地址 | 未使用 README 中出现的任何示例地址（`0x60430248…`、`0x602Da93e…`）作为测试对象；PoC 中的 `0x5FbDB23156…` 是本地部署的确定性地址 |
| 合约改动 | **无**。被测文件 `ping-receiver.sol` 哈希保持 `ac067edb…51a499` 不变 |
| 依赖 | 仅在 `ping-receiver/` 内 `npm install`（233 包），未触碰 `relayer/`、`cross-ping/` |
| 密钥 | 未使用任何真实私钥；PoC 中的账户为 `Wallet.createRandom()` 生成的临时地址，余额由 `hardhat_setBalance` 注入 |

### 3.3 明确未做的事

- 未对 Holesky / Hoodi / Vara 主网或测试网上的任何实例发起调用、扫描、fuzz 或 DoS。
- 未尝试与任何 relayer 实例交互或污染其状态。
- 未采集、存储或使用任何第三方私钥、凭证或个人信息。
- 未验证"桥协议本体是否存在缺陷"——该部分在 M0 即被划为外部信任假设。

---

## 4. 性质声明

本报告与全部配套产物：

1. 是**独立安全审查**（Independent Security Review）的产物，由独立审查者在本地完成，**不代表客户委托审计**（not a commissioned audit），未与项目方建立任何委托、雇佣或保密关系。
2. **不构成安全担保**（no warranty, express or implied）。审查范围受 M0 明确限定：仅覆盖 Ethereum 接收合约与部分 relayer 逻辑；Rust 程序作为黑盒、桥协议本体、第三方库、部署实例与运营面均被排除。
3. **不是**对项目整体安全性的评价。未发现问题的区域不等于不存在问题；本次仅报告经本地复现确证的两条不变式缺失。
4. 所有结论以文末列明的源码哈希、执行环境与前提假设为限；上游代码变更、依赖升级或部署拓扑变化后，结论需重新推导。
5. 严重性评级已按语境二分（本项目 Medium / 模板复用 High），未夸大当前形态的实际影响。
6. 文中引用的官方文档仅用于确立"应用层自行认证来源"这一规范基准，不构成对桥实现的安全背书。

---

## 5. 时间线

| 时间 | 事件 |
|---|---|
| 2026-12-03 | M0：核查披露政策（结论：不存在）；确认上游来源与快照状态；划定深度审查范围 A1–A5 与排除项 |
| 2026-12-03 | M1：建立威胁模型（对手能力、资产、T1–T5 信任假设）；提出 7 条不变式 I0–I7 并映射至代码位置 |
| 2026-12-03 | M2：编写并在本地 Hardhat 网络执行 PoC（`test/exploit.js`，5 用例），确证 I1、I3 缺失；记录 `gasUsed` 恒定与 `storage` 全零证据 |
| 2026-12-03 | M2：审查者本人在独立 PowerShell 会话中二次复现，结果一致（`5 passing`，`distinct events = 1`，`storage after 3x = 全 0`） |
| 2026-12-03 | M3：产出 `findings.md` 与本披露日志，证据包归档 |
| 2026-12-03 | 决定以个人作品集（GitHub）形式脱敏公开；§1.3 第 3、4 条相应修订，修订前原文归档为 [`notes/disclosure_log.original-2026-12-03.md`](notes/disclosure_log.original-2026-12-03.md)；审查者签署 |
| — | 未向项目方报告（无披露渠道）；本日志待后续条件触发时追加 |

---

## 6. 证据包清单

| 文件 | 说明 | sha256 |
|---|---|---|
| [notes/M0-scope.md](notes/M0-scope.md) | 授权边界与范围收敛 | `19c3cdac…9f779910` |
| [notes/M1-threatmodel.md](notes/M1-threatmodel.md) | 威胁模型 + 不变式 + 代码映射 | `895c75d6…bebaaee5e` |
| [notes/M2-poc.md](notes/M2-poc.md) | 可达性论证与本地复现说明 | `64b1d38a…df38fd8` |
| [notes/M2-poc-run.log](notes/M2-poc-run.log) | PoC 原始运行日志 | `fae910db…ef5b20e` |
| [notes/disclosure_log.original-2026-12-03.md](notes/disclosure_log.original-2026-12-03.md) | 本日志的**修订前原文**（含署名，保留"不公开披露"表述；仅链接前缀按 `notes/` 层级适配） | `fda78fa2…` |
| [findings.md](findings.md) | 核心发现报告（IR-01-cross-ping-001） | `a74402d8…` |
| `disclosure_log.md` | 本文件 | 自引用，不做哈希校验 |
| [poc/exploit.js](poc/exploit.js) | PoC 测试件（5 用例，5 passing） | `d8c7ca74…30c81e2` |
| [target/ping-receiver.sol](target/ping-receiver.sol) | 被测源码快照（commit `7e6378ba…`，未修改） | `ac067edb…51a499` |

补充说明：

1. `notes/` 下四份工作底稿为**逐字节原样复制**（哈希与审查当时记录一致，未做任何改写）。其正文中出现的相对路径（如 `ping-receiver/test/exploit.js`、`_review/01-cross-ping/`）指向审查当时的原始工作目录布局，属历史记录，不代表作品集当前结构。
2. 运行时依赖（`node_modules/`、`artifacts/`、`cache/`）被项目 `.gitignore` 覆盖，不纳入证据包，可由 `npm install` 与 `npx hardhat compile` 完整重建。
3. 被测源码在作品集内以只读快照形式提供（`target/`），来源 commit 为 `7e6378ba65a3fe17898922fa97d626e9b0eb0a71`，逐字节未改动。

---

## 7. 审查者签署栏

| 项 | 内容 |
|---|---|
| 审查者 | `[wuka]`（独立审查者，非项目方成员） |
| 审查类型 | 独立安全审查（Independent Security Review），非委托审计 |
| 范围依据 | `notes/M0-scope.md` |
| 结论依据 | `notes/M1-threatmodel.md`、`notes/M2-poc.md`、`notes/M2-poc-run.log`、`poc/exploit.js` |
| 签署日期 | 2026-12-03 |
| 声明 | 本人确认：本次审查全程未对任何已部署的真实链上实例发起攻击，未使用任何真实私钥；未向项目方报告本发现（该项目无披露渠道），本作品集系脱敏后的技术能力证明，不提交至上游仓库、不以漏洞报告名义向第三方分发，承诺不用于任何真实链上攻击。 |
