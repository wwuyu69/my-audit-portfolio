# M0 任务卡 — most 跨链桥审计：工作台建立与基线锁定

- 项目：`most`（Aleph Zero Foundation 双向跨链桥，EVM ⇄ Substrate ink!）
- 审计代号：`05-aleph-most`
- 阶段：M0（工作台 / 基线 / 隔离），**不含任何源码审查与执行动作**
- 状态：已交付，待委托人确认基线
- 记录人：审计员（安全团队内部编号 A-05）

---

## 1. 阶段目标

在不接触业务源码逻辑、不执行任何编译或测试的前提下，建立可复现、可回滚、与仓库隔离的审计工作台，并把审计对象冻结在一个确定的提交上。M0 的产出是"审计可信度"的地基：后续每一条漏洞结论，都必须能追溯到本阶段锁定的 commit 与文件指纹。

## 2. 交付物清单

| 编号 | 交付物 | 位置 | 状态 |
|---|---|---|---|
| D1 | 工作台目录骨架 | `00-m0/ … 30-report/`、`src_fixed/`、`test/_poc_/`、`test/_holds_/` | 完成 |
| D2 | M0 任务卡 | `00-m0/M0-task-card.md` | 完成 |
| D3 | 范围与授权声明 | `00-m0/scope.md` | 完成 |
| D4 | 防污染隔离规则记录 | `00-m0/isolation.md` | 完成 |
| D5 | 基线锁定记录 | `00-m0/baseline-lock.md` | 完成 |
| D6 | 污染源隔离清单 | `00-m0/contamination-inventory.md` | 完成 |
| D7 | 基线原始证据 | `00-m0/evidence/raw/*` | 完成 |
| D8 | 依赖锁文件指纹 | `00-m0/evidence/lockfile-status.txt` | 完成 |
| D9 | 敏感信息扫描与脱敏自检 | `00-m0/evidence/secrets-scan.txt`、`00-m0/redaction-selfcheck.md` | 完成 |
| D10 | 审计工作区忽略规则 | `.git/info/exclude`（仅本地，不改动受版本控制的 `.gitignore`） | 完成 |

## 3. 阶段边界（M0 禁止事项）

1. 不阅读任何业务实现源码正文（`*.sol`、`*.rs`、`*.ts` 中除顶层清单与配置文件之外的内容）。
2. 不执行 `cargo build/test`、`npm test`、`hardhat test`、`make`、`docker compose`、`forge` 等任何构建或测试命令。
3. 不做漏洞判定、不做威胁建模结论、不提交任何疑似问题清单。
4. 不修改受版本控制的文件；工作台自身文件不进入 Git 索引。
5. 不触碰历史审计目录（见 `00-m0/isolation.md` 第 2 节红线）。

## 4. 验收标准

- [x] 目录骨架符合既定命名（`00-m0/`、`10-m2/`、`20-m3/`、`30-report/`、`src_fixed/`、`test/_poc_/`、`test/_holds_/`）。
- [x] `git status` 在 M0 开始与 M0 结束时均为干净状态（工作台已被本地 exclude 规则屏蔽）。
- [x] 基线 commit、tree 对象、索引指纹、15 个依赖锁文件 SHA-256 全部留存。
- [x] 污染源清单只登记路径，未读取任何被列文件内容。
- [x] 敏感信息扫描覆盖全部受版本控制文本文件，输出值全部掩码。
- [x] 可证明未访问 `my-audit-portfolio` 与 `01`–`04` 历史目录。

## 5. 环境现状（影响后续阶段的已知缺口）

| 项 | 期望 | 实测 | 影响 |
|---|---|---|---|
| Rust 工具链 | `nightly-2024-04-28`（`rust-toolchain.toml` 锁定），含 `wasm32-unknown-unknown`、`x86_64-unknown-linux-musl` | 本机无 rustup toolchain，PATH 无 `cargo`/`rustc` | M2 编译/不变量实验前必须安装锁定版本工具链，否则基线不可复现 |
| Node.js | `.tool-versions` 声明 `20.6.0` | 本机 `v22.22.3`，`npm 10.9.8` | 需用 `20.6.0` 复现依赖树；版本漂移可能影响 `eth/`、`azero/` 脚本行为 |
| Docker | `devnet-*` 编排依赖 | 无 `docker` | 本地链环境不可用，端到端复现需另定方案 |
| 包管理器 | `pnpm` 未在依赖中出现 | 无 `pnpm` | 使用 `npm ci` 即可，不影响结论 |

## 6. 后续阶段（待下发）

- **M1**：接口与资产清单（合约 ABI、外部入口、资产流向、信任边界）——仅静态清点，需委托人确认基线后启动。
- **M2**：不变量与攻击面建模（复用 `templates/foundry-invariant-kit` 结构，落地到 `10-m2/invariant/`）。
- **M3**：PoC 与验证（`test/_poc_/` 为唯一合法 PoC 落点，`test/_holds_/` 存放挂起的待验证假设）。
- **M4**：修复建议与复测（`src_fixed/` 存放补丁副本，不直接改原仓库）。

## 7. 签署

- 基线确认人：委托人（待确认）
- 记录人：审计员 A-05
- 记录时间：2026-12-05
