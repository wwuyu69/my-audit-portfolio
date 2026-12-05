# M0 任务卡 · 工作台建立与基线锁定

| 字段 | 内容 |
| --- | --- |
| 项目代号 | `04-rsk-tokenbridge`（RSK ↔ ETH Token Bridge 合约层） |
| 阶段 | M0（工作台 + 基线锁定） |
| 状态 | 已交付，等待基线确认后放行 M1 |
| 执行 | 审计员（本地只读勘察） |
| 基线日期 | 2026-12-05 |
| 代码基线 | `29f0ac0f93a9bb49e90d7cebae614e1236864fec`（`master`，`v3.0.1-Pre-25-g29f0ac0`） |
| 审计根目录 | `D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge` |

## 1. 本阶段唯一目标

在不触碰任何被审代码语义的前提下，把审计现场搭好、把基线钉死、把污染源圈出来。M0 的产出是一套**可复现、可对照、不污染原仓库**的审计工作台。

## 2. 交付物

| 编号 | 交付物 | 落点 |
| --- | --- | --- |
| D1 | 标准目录骨架 | `00-m0/` `10-m2/` `20-m3/` `30-report/` `src_fixed/` `test/_poc_/` `test/_holds_/` `test/kit/` `_quarantine/` `_audit_cache/` |
| D2 | 本任务卡 | `00-m0/M0-task-card.md` |
| D3 | 范围与授权声明 | `00-m0/scope.md` |
| D4 | 防污染隔离规则 | `00-m0/isolation-rules.md` |
| D5 | 污染源登记表（仅路径，不含内容） | `00-m0/pollution-register.md` |
| D6 | 基线记录（commit / status / 依赖锁 / 工具链） | `00-m0/baseline.md` + `00-m0/_baseline/*` |
| D7 | 脱敏与去机痕化自检 | `00-m0/sanitization-checklist.md` + `00-m0/_baseline/secret-scan.txt` |
| D8 | 本地排除规则（审计产物不出现在 `git status`） | `.git/info/exclude`（本地元数据，未改动受控 `.gitignore`） |

## 3. 明确非目标（本阶段红线）

1. 不阅读 `bridge/contracts/**/*.sol` 的任何实现语义 —— 只登记文件路径与数量（84 个 `.sol`）。
2. 不执行 `npm install` / `npm run compile` / `npm run test` / `npx hardhat` 等任何构建或测试命令。
3. 不对任何函数、权限、资金流做出判断，不产生漏洞假设。
4. 不连接任何链上节点（RSK 主网 / 测试网 / 以太坊 / Infura），不发交易。
5. 不写入被审目录：`bridge/` 下除 Git 忽略项外零改动。

## 4. 验收标准

- [x] `git status --porcelain --untracked-files=all` 为空（工作区与基线一致）。
- [x] 基线四要素齐全：HEAD commit、`git status`、依赖锁状态、编译工具链版本。
- [x] 污染源全部以路径形式登记，未读取其内容。
- [x] 审计目录已进入本地排除表，后续阶段的产物不会污染仓库。
- [x] 脱敏扫描完成：A 级（真实凭据）0 命中，C 级（公网 IP）0 命中。
- [x] 全部文档通过去机痕化用词自检。

## 5. 下游阶段接口

| 阶段 | 入口条件 | 主要动作 |
| --- | --- | --- |
| M1 源码测绘 | 基线确认 | 目录/契约角色/调用关系梳理，形成 `10-m2/_inventory/` |
| M2 逐模块审计 | M1 清单冻结 | 按信任边界拆分，写入 `10-m2/findings/` |
| M3 PoC 与修复验证 | 候选问题定稿 | `test/_holds_/`（不变式）与 `test/_poc_/`（确定性复现）双轨 |
| M4 报告 | PoC 双轨齐备 | `30-report/` |

## 6. 待确认事项（需委托方裁定）

1. 本克隆仅含 `bridge/` 与 `docs/`，`federator/` 目录缺失（`Dockerfile`、`README.md` 有引用）。是否将联邦者（oracle/relayer）侧纳入后续阶段？当前默认：**不纳入**，审计面聚焦合约层。
2. 编译环境：仓内声明 `node 16`（`.nvmrc` = `16.14`、`engines.node = 16`），本机默认 `22.22.3`。M1 起需切换到 16.x 或容器化，避免 hardhat/solc 版本漂移。
3. 是否允许在 `bridge/` 内安装依赖（`node_modules`、`artifacts`、`cache` 均已被 `bridge/.gitignore` 覆盖）。当前建议：**允许，且仅限这三类忽略项**。

---

签署：审计员 · 2026-12-05
