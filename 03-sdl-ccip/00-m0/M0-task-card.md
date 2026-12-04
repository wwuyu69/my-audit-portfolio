# M0 Task Card — 03-sdl-ccip（SDL CCIP Bridge）

| 项 | 值 |
|---|---|
| 阶段 | **M0 只读建档**（零判定 / 零执行 / 零测试） |
| 建立日期 | 2026-12-04 (+08:00) |
| 基线 HEAD | `0fa34a20170b5ae052d8abe20dfd302d055ec251`（`main`，工作区 clean） |
| 状态 | 待复核（Product Owner 复核后方可开启 M1） |
| 本阶段写入范围 | 仅 `00-m0/` 下 3 个 Markdown 文件 |

---

## 1. 项目身份

| 项 | 值 |
|---|---|
| 仓库 | `<仓库地址已脱敏>`（`origin`） |
| 本地路径 | `<审计工作区>\03-sdl-ccip` |
| 系统定位 | ERC-4626 LP 金库 + Chainlink CCIP 跨链结算的跨链流动性系统（**应用层**，非 CCIP 协议本体） |
| 语言 / 框架 | Solidity `0.8.24`（pragma 锁定）/ Foundry（forge `1.10.1`） |
| 依赖 | OpenZeppelin `5.0.2`、chainlink-ccip `1.6.1`、forge-std（均以 submodule 声明，**当前未安装**） |
| 部署模型 | 非可升级（无 proxy），部署即三暂停，admin 为 2 步移交 + timelock |
| 链下配套 | 3 个 Chainlink CRE workflow + 合成情报 scripts + Flask 参数建议端点 |

**合约清单（实测行数，含空行与注释）**

| 文件 | 行数 | 部署 | 角色 |
|---|---|---|---|
| `src/LaneVault4626.sol` | 635 | 是 | 核心金库：5 桶记账 + 双状态机 + FIFO 队列 + 角色制 |
| `src/LaneSettlementAdapter.sol` | 105 | 是 | CCIP 接收端：来源白名单 + 3 元组重放保护 + payload 域绑定 |
| `src/LaneQueueManager.sol` | 92 | 是（由金库构造时创建） | 只追加 FIFO 赎回队列，不可取消 |
| `src/LaneVaultScaffold.sol` | 227 | **否**（仿真对应物） | 镜像链下 Python 不变量模型，无转账、无外部集成 |

---

## 2. M0 目标

1. **锁定基线**：记录 commit、分支、工作区状态、逐文件 sha256 与 git blob id，形成 M1/M3 的漂移判据。
2. **划清范围**：明确纳入 / 排除的路径，并把历史审计产物列为禁读污染源。
3. **建立信任模型 v0**：梳理资产、信任边界、角色权限、状态机、攻击面与候选不变量，全部以 **待证伪假设（TM-xx）** 形式记录。
4. **交接双轨规范**：把 `_holds`（预期 RED）/ `_poc_`（预期 GREEN）的命名与语义写进 scope，供 M2 直接落地。

---

## 3. M0 明确不做

- 不做任何漏洞判定、不给严重级别、不写"发现"（本阶段所有条目都是假设）。
- 不执行 `forge build` / `forge test` / `forge install` / `cast` / `anvil`。
- 不安装依赖、不初始化 submodule、不生成 `out/`、`cache/`、`broadcast/`。
- 不修改 `src/`、`test/`、`script/`、配置文件、`.gitignore`。
- 不执行 `git commit` / `git add` / `git push` / `git checkout` / `git clean`。
- 不读取、不引用任何历史审计报告与旧 PoC 断言（见第 6 节污染源清单）。

---

## 4. 范围

**纳入（M0 读，M1 起深读）**

| 路径 | M0 处理 |
|---|---|
| `src/*.sol`（4 个） | 全量只读通读，作为威胁建模唯一事实来源 |
| `script/Deploy.s.sol`、`script/DeployDemo.s.sol` | 只读，用于确认部署期信任边界（角色授予、暂停初态、router 注入） |
| `foundry.toml`、`remappings.txt`、`.gitmodules`、`package.json`、`foundry.lock`、`.gitignore` | 只读，用于工具链与依赖锚定 |
| `README.md`、`CLAUDE.md`、`docs/workflows/paperclip-operating-model.md` | 只读，用于系统意图与运维模型（**不作为安全结论依据**） |
| `workflows/`、`scripts/`、`platform/` | 仅列目录与文件规模，链下面在威胁模型中单列 L 级章节 |
| `test/` | M0 只记录文件名与 blob id，**不读内容**（含既有结论编号，属污染） |

**排除（M0 及后续均不读，除 Product Owner 书面解禁）**

见 `scope.md` 第 4 节逐条清单。

---

## 5. 交付物与验收标准

| # | 交付物 | 验收标准 |
|---|---|---|
| D1 | `00-m0/M0-task-card.md` | 目标 / 范围 / 不做 / 红线 / 污染源 / 工具链 / 阶段出口齐备，且与 scope 无矛盾 |
| D2 | `00-m0/scope.md` | 基线 commit 与 clean 状态可复现；12 行哈希基线表数值与实测一致；纳入/排除清单可逐条执行；漂移检测命令可直接粘贴运行 |
| D3 | `00-m0/threat-model-v0.md` | 资产清单、信任边界图、权限矩阵、状态机、链上 TM 假设、链下 L 级假设、暂停覆盖矩阵、候选不变量齐备；每条假设有验证方式与优先级；首行声明"非结论" |
| D4 | 自检报告 | 目录树只新增 3 文件；交叉引用一致；基线数字与实测一致；`src/` 零写入；`git status` 输出留档 |

---

## 6. 污染源清单（M0 全程禁读，M1 起继续禁读）

既往审计产物会把"已知结论"提前注入，使本次复核退化为对旧结论的确认偏误，故整类排除：

| # | 路径 | 类型 |
|---|---|---|
| P1 | `AUDIT-REPORT.md`（根） | 官方审计报告 |
| P2 | `docs/AUDIT-REPORT.md` | 官方审计报告（Phase 1，9 阶段方法论） |
| P3 | `docs/DEEP-AUDIT-REPORT.md` | 官方审计报告（跨系统深审） |
| P4 | `report.md`（根） | 审计报告 |
| P5 | `aderyn-report.md`（根） | 静态分析器报告 |
| P6 | `SCAN-CAMPAIGN-REPORT.md`（根） | 扫描活动报告 |
| P7 | `.audit/findings/feynman-pass1.md` | 历史 findings |
| P8 | `.audit/findings/nemesis-verified.md` | 历史 findings（含验证态） |
| P9 | `.audit/findings/phase0-recon.md` | 历史 findings |
| P10 | `.audit/findings/phase1-dual-mapping.md` | 历史 findings |
| P11 | `.audit/findings/phase4-feedback.md` | 历史 findings |
| P12 | `.audit/findings/phase5-journey.md` | 历史 findings |
| P13 | `.audit/findings/phase6-verification.md` | 历史 findings |
| P14 | `.audit/findings/state-pass2.md` | 历史 findings |
| P15 | `test/DeepAudit.t.sol` | 旧审计断言（文件名与用例编号泄露既往结论） |
| P16 | `test/AdvancedAudit.t.sol` | 旧审计断言（ADV-01…15） |
| P17 | `test/SecurityAudit.Attacks.t.sol` | 旧攻击回归（ATK-B01…B10） |
| P18 | `test/ScanCampaignFindings.t.sol` | 历史扫描 remediation 回归 |

**处理方式**：M0 仅记录路径与文件大小，不读取内容；M1/M2 若需对照"是否已被历史审计覆盖"，改为由 Product Owner 在隔离环境转述结论摘要，不把原文引入工作上下文。

---

## 7. 工具链现状（M0 实测）

| 工具 | 状态 | 路径 / 版本 |
|---|---|---|
| `forge` | 可用，**不在 PATH** | `C:\Users\Administrator\.foundry\bin\forge.exe` → `1.10.1`（commit `7c15a1dd`） |
| `git` | 可用，**不在 PATH**（仅 GitHub Desktop 内置） | `C:\Users\Administrator\AppData\Local\GitHubDesktop\app-3.5.12\resources\app\git\cmd\git.exe` |
| `lib/`（submodule） | **未初始化，目录不存在** | `.gitmodules` 声明 OZ / chainlink-ccip / forge-std |
| `out/`、`cache/`、`broadcast/` | 不存在 | — |

**M1 前置动作（不在 M0 执行）**：在项目目录内执行 `forge install`（或 `git submodule update --init --recursive`）以补齐 `lib/`，使 `forge build` 可跑；该动作只影响本项目目录，不触碰相邻项目。

**编译参数锚定**：`solc 0.8.24`、`optimizer = true` / `runs = 200`、`fuzz.runs = 256`、`invariant.runs = 256` / `depth = 48`、`fs_permissions = read-write ./`。

---

## 8. 双轨测试规范交接（M2 起生效，M0 不产生任何测试）

| 轨道 | 目录（M1 已建） | 语义 | 对现状的预期 | 修复后预期 |
|---|---|---|---|---|
| **HOLD** | `test/_holds/` | 断言"系统应保持的安全性质"（不变量 / 权限 / 会计恒等式） | **RED**（性质未成立，即缺陷成立） | GREEN |
| **POC** | `test/_poc_/` | 攻击复现脚本，用最小步骤拿到可观测收益或状态破坏 | **GREEN**（攻击成功） | RED |

配套规则：

1. **src 只读**：`_holds/`、`_poc_` 只允许继承 / 调用 / 断言，不得修改 `src/`；测试辅助放在测试目录内。
2. **基线漂移检查**：任何测试运行前后比对 `scope.md` 第 6 节哈希表，`src/` 哈希变动即中止并回溯。
3. **修复落点**：M3 的修复代码只写 `src_fixed/`，与原文件并存，形成可 diff 的对照；不原地改 `src/`。
4. **命名**：`HOLD-<不变量号>-<短名>.t.sol`、`POC-<TM 号>-<短名>.t.sol`。
5. M0 **不预建** `_holds/`、`_poc_` 空目录（避免出现"已覆盖"的视觉错觉）；M1 起在 `test/_holds/`、`test/_poc_/` 落地。

> 语义若与本仓既有习惯相反（即 `_holds` 历史含义为"攻击成立"），M2 开工前一句话修正，命名规则其余不变。

---

## 9. 阶段路线与出口条件

| 阶段 | 内容 | 出口条件 |
|---|---|---|
| **M0**（本卡） | 只读建档：task card / scope / threat model v0 | 3 文件复核通过 + 基线哈希锁定 + 污染源清单确认 |
| M1 | 逐函数语义审计：为每条 TM 假设建立可判定命题，补齐链下面阅读 | 假设全部转为「成立 / 不成立 / 需动态验证」三态 |
| M2 | 双轨测试：`_holds` RED + `_poc_` GREEN，基线漂移检查常态化 | 每条成立的假设有 POC；每条候选不变量有 HOLD |
| M3 | 修复：`src_fixed/` 对照实现 + 回归双轨翻转 | POC 转 RED、HOLD 转 GREEN，`src/` 哈希不变 |

---

## 10. 红线（本阶段及全程）

1. **不越界**：绝对不读 / 改 / 删本目录外任何文件，尤其 `01-cross-ping`、`02-boss-bridge`（同级的 `04-rsk-tokenbridge`、`05-aleph-most`、`_review`、`my-audit-portfolio` 同样视为界外）。
2. **不破坏**：禁止 `rm -rf`、`git clean`、`git reset --hard`、批量删除、强推。
3. **不读审计报告**：第 6 节 P1–P18 全部禁读，防止结论污染。
4. **src 只读**：M0–M2 期间 `src/` 仅可读；修复只落 `src_fixed/`（M3）。
5. **不擅自提交**：任何 `git add` / `commit` / `push` 需 Product Owner 明确指示。
6. **不改仓库配置**：`.gitignore`、`foundry.toml`、`remappings.txt` 不因 M0 而变更；`00-m0/` 留在工作区不跟踪。

---

## 11. 退出条件（Checklist）

- [x] 目录勘察完成，系统类型与合约清单确认
- [x] 基线 commit / 分支 / 工作区状态记录并可复现
- [x] 12 行哈希基线表落盘（sha256 + git blob id）
- [x] 污染源 18 条逐条列名并禁读
- [x] 信任边界 6 条、角色 5 类、状态机 2 套、攻击面假设 TM-01…TM-20 成文
- [x] 暂停覆盖矩阵与记账双口径专题成文（不判定）
- [x] 双轨命名与 src 只读规则交接至 M2
- [x] `00-m0/` 之外零写入、`src/` 哈希未变
- [ ] **Product Owner 复核通过 → 开启 M1**

## 12. 变更记录

| 日期 | 变更 | 影响 |
|---|---|---|
| 2026-12-04 | 初版建立（M0） | — |
