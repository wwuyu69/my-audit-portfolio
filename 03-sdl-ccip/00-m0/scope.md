# Scope — 03-sdl-ccip（M0 基线锁定）

> 本文件是 M1/M2/M3 的唯一范围与漂移判据。任何范围变更必须在本文件第 11 节追加 ChangeLog，不得口头变更。
> 建立日期：2026-12-04 (+08:00)

---

## 1. 仓库身份与基线

| 项 | 值 |
|---|---|
| 仓库 URL（origin） | `<仓库地址已脱敏>` |
| 本地路径 | `<审计工作区>\03-sdl-ccip` |
| 当前分支 | `main`（唯一本地分支，跟踪 `origin/main`） |
| **基线 commit** | `0fa34a20170b5ae052d8abe20dfd302d055ec251` |
| 短 hash | `0fa34a2` |
| commit 时间 / 作者 | 2026-04-22 18:12:45 +0300 / `<项目维护者>` |
| commit 标题 | `docs(readme): clarify SentinelRegistry source provenance (#6)` |
| 提交总数 | 18（首个：`38eb318` 2026-03-08 `SDL CCIP Bridge — cross-chain token bridge`） |
| 克隆时间 | 2026-12-03 19:18 (+08:00)，完整克隆（非 shallow） |
| 远端其它分支（仅 refs，未 checkout） | `chore/add-security-audit-skill`、`chore/remove-security-audit-skill`、`chore/update-gitignore`、`codex/standardizor-rollout-20260422`、`fix/security-audit` |

**审计对象即此 commit。** 后续任何 `git pull` / 切分支都会使本文件失效，须先追加 ChangeLog 并重算第 6 节哈希。

---

## 2. 工作区状态证明（M0 实测）

```
$ git -C <repo> rev-parse HEAD
0fa34a20170b5ae052d8abe20dfd302d055ec251

$ git -C <repo> status --porcelain=v1
（空输出 → 工作区 clean）

$ git -C <repo> submodule status
（空输出 → 3 个 submodule 均未初始化）

$ Test-Path <repo>\lib
False
```

- `lib/`、`out/`、`cache/`、`broadcast/` 均不存在 → **M0 无任何编译产物，纯静态基线**。
- `foundry.lock` 为仓库跟踪文件（虽列入 `.gitignore`），已在哈希表中锁定。

---

## 3. 纳入范围

| 类别 | 路径 | 用途 | 访问级别 |
|---|---|---|---|
| 链上核心 | `src/LaneVault4626.sol` | 主要审计对象（资金、角色、记账、状态机、队列） | 只读 |
| 链上核心 | `src/LaneSettlementAdapter.sol` | CCIP 边界（来源白名单、重放、域绑定） | 只读 |
| 链上核心 | `src/LaneQueueManager.sol` | FIFO 队列语义与越权面 | 只读 |
| 参考实现 | `src/LaneVaultScaffold.sol` | 与链下模型的一致性参照（不部署） | 只读 |
| 部署面 | `script/Deploy.s.sol`、`script/DeployDemo.s.sol` | 部署期角色授予、暂停初态、router 注入 | 只读 |
| 构建配置 | `foundry.toml`、`remappings.txt`、`.gitmodules`、`package.json`、`foundry.lock` | 工具链与依赖锚定 | 只读 |
| 工程约束 | `.gitignore`、`CLAUDE.md` | 工程规则（不修改） | 只读 |
| 系统意图 | `README.md`、`docs/workflows/paperclip-operating-model.md`、`docs/verification.md`、`docs/how-it-works.md`、`CHAINLINK.md` | 理解设计意图；**不作为安全结论依据** | 只读，结论需源码复核 |
| 链下面（L 级） | `workflows/{vault-health,bridge-…-advisor,queue-monitor}/**`、`scripts/*.mjs|*.sh`、`platform/bridge_analyze_endpoint.py` | 威胁模型第 7 章单列，不与链上资金面混排 | M1 起只读 |
| 测试清单 | `test/*.t.sol`（文件名与 blob id） | 仅建立"存在哪些既有断言"的目录索引 | **M0 不读内容** |

---

## 4. 排除范围（禁读，除非 Product Owner 书面解禁）

### 4.1 历史审计产物（结论污染源）

| # | 路径 | 禁读理由 |
|---|---|---|
| P1 | `AUDIT-REPORT.md` | 官方审计报告 |
| P2 | `docs/AUDIT-REPORT.md` | 官方审计报告（Phase 1） |
| P3 | `docs/DEEP-AUDIT-REPORT.md` | 官方审计报告（跨系统深审） |
| P4 | `report.md` | 审计报告 |
| P5 | `aderyn-report.md` | 静态分析器报告 |
| P6 | `SCAN-CAMPAIGN-REPORT.md` | 扫描活动报告 |
| P7 | `.audit/findings/feynman-pass1.md` | 历史 findings |
| P8 | `.audit/findings/nemesis-verified.md` | 历史 findings（已验证态） |
| P9 | `.audit/findings/phase0-recon.md` | 历史 findings |
| P10 | `.audit/findings/phase1-dual-mapping.md` | 历史 findings |
| P11 | `.audit/findings/phase4-feedback.md` | 历史 findings |
| P12 | `.audit/findings/phase5-journey.md` | 历史 findings |
| P13 | `.audit/findings/phase6-verification.md` | 历史 findings |
| P14 | `.audit/findings/state-pass2.md` | 历史 findings |

### 4.2 旧审计断言（文件名与用例编号即泄露结论）

| # | 路径 | 泄露内容 |
|---|---|---|
| P15 | `test/DeepAudit.t.sol` | 深审编号与断言意图 |
| P16 | `test/AdvancedAudit.t.sol` | `ADV-01…ADV-15` 既有边界结论 |
| P17 | `test/SecurityAudit.Attacks.t.sol` | `ATK-B01…B10` 既有攻击结论 |
| P18 | `test/ScanCampaignFindings.t.sol` | 历史扫描 remediation 项 |

> 其余 `test/*.t.sol`（`LaneVault4626.t.sol`、`*Fuzz`、`*Invariant`、`*EnhancedInvariants`、`*Attacks`、`LaneSettlementAdapter.t.sol`、`LaneVaultScaffold.t.sol`、`E2E.t.sol`）M0 不读；M1 若读，须先确认其中不含结论性叙述，且读后须记录"已读清单"以防无意识引用。

### 4.3 其它

| 路径 | 理由 |
|---|---|
| `lib/**`（未安装） | 第三方依赖，不在本次审计口径内；如需审 OZ/CCIP 需单独立项 |
| 本仓库之外的一切路径 | 见第 5 节边界 |

---

## 5. 文件系统边界（硬约束）

**允许读写**

- 可写：`<repo>\00-m0\**`（M0）；`<repo>\10-m2\**`（M2 起，文档与合并分析）；`<repo>\src_fixed\**`（M3 起）
- 只读：`<repo>\` 下第 3 节所列路径

**绝对禁止**

- 读取 / 修改 / 删除 `<repo>` 之外的任何文件，重点包括同级的 `01-cross-ping`、`02-boss-bridge`，以及 `04-rsk-tokenbridge`、`05-aleph-most`、`_review`、`my-audit-portfolio`。
- `rm -rf`、`git clean -fdx`、`git reset --hard`、`git checkout -- .`、批量删除、强推。
- 修改 `.gitignore` / `foundry.toml` / `remappings.txt` 以"适配"审计（M0 起冻结，需变更走 ChangeLog）。
- 任何 `git add` / `commit` / `push`，除非 Product Owner 明确指示。

---

## 6. 哈希基线表（M1/M3 漂移判据）

采集方式：`Get-FileHash -Algorithm SHA256`（工作区字节）+ `git ls-tree -r HEAD`（仓库 blob）。
判定规则：**sha256 相同 → 未漂移**；sha256 变而 blob id 不变 → 行尾/编码差异（Windows CRLF 风险）；两者皆变 → 真实内容漂移，立即中止并回溯。

| # | 文件 | 行数 | SHA-256（工作区） | git blob id |
|---|---|---|---|---|
| 1 | `src/LaneVault4626.sol` | 635 | `06e5127f0230acb031b168f454a2c6cf8fc486fc325e7c109b32cb1199034199` | `c1b8d1a2f3cf58bc24dec374508a3a7e9b5f2e9e` |
| 2 | `src/LaneSettlementAdapter.sol` | 105 | `47ec4c4590633bfe348f9f0c899c3a3b7cd649c6a2dcbbb58409d4e2f8ca071b` | `048c426cd1adf5270775ed023b71c334628968c5` |
| 3 | `src/LaneQueueManager.sol` | 92 | `9f0c2cff0556b2ff26736edd17164fbaeedecdbe4bddd318c7cc23d1dbe8a7dd` | `9116b7288484165e53f7b755c3d967754b5a9c87` |
| 4 | `src/LaneVaultScaffold.sol` | 227 | `bcc7ddb158e7ac11ea703a53dd0f22e5a0a0cca110ea4cf24cbd91f84b50230d` | `4197f44d451eac3bb0af40b37024a24f5d17c734` |
| 5 | `foundry.toml` | 21 | `177f1e8f90e3ff2c92f27eb7d4103c1ef2ba4d021aca0c99155e984c3bb933bc` | `b58c450e150d77bd348228d1ee5cc89733be30da` |
| 6 | `remappings.txt` | 4 | `77d3a1f0883064cfd67aeeac181ffabef8b7430f6ca86ad6dbf478f0e8a580ce` | `f75c413bec295ad3437684338ad57b66e748eae0` |
| 7 | `.gitmodules` | 9 | `81a7ace2c6e30e0afda5d8645b0dcdb61bb929c10c4ed6a1e830b0793c178769` | `1c2659514393e5e7ae6ac31a35c1dfefe7b02b55` |
| 8 | `script/Deploy.s.sol` | 76 | `b841b3254421c29f7a4aff0a393590308eef3f68b30ba1fccd09b767ae81e1dd` | `c43c58df541fae722bc20a058d95988ca7d90f2f` |
| 9 | `script/DeployDemo.s.sol` | 70 | `bdf4c6ee7b4796948c9f2f0afabf06b34c9244a70e2ae4e708bb83fe9df0c10e` | `80c4e1ba1e485e5ac9f7303825aa8a4c6774b2d6` |
| 10 | `.gitignore` | 47 | `3345f36623f25181a05552fbaed99d2dee85ac000f7603d63d11bc684f3bf9da` | `5bb1d838b10589a28bf8fd4b4fd49dab6f2680b4` |
| 11 | `package.json` | 15 | `0141819f97ac6be451809195ab964a39dda733c84804ad44c934132524327596` | `0d60583d45bea0b9a0047b3c06abd15c04f74b9c` |
| 12 | `foundry.lock` | 14 | `467c658b4dfe4d98f1e40718f387ca3bf1a0c2d98e1f497e393c2c7a1f546edb` | `b5d17aaff5353a2105235c72c7815d2d1949fe92` |

**未被本表锁定但纳入范围的只读文件**：`README.md`、`CLAUDE.md`、`CHAINLINK.md`、`docs/**`（P1–P3 除外）、`workflows/**`、`scripts/**`、`platform/**`。它们不参与资金路径，漂移不影响结论，但 M1 引用其内容时须注明读取日期。

---

## 7. 工具链与编译参数锁定

| 项 | 锁定值 | 备注 |
|---|---|---|
| Solidity | `0.8.24`（pragma 精确锁定，无浮动） | 产出 `PUSH0`，需 Shanghai+ 链 |
| `forge` | `1.10.1`（commit `7c15a1dd`） | 不在 PATH，绝对路径 `C:\Users\Administrator\.foundry\bin\forge.exe` |
| optimizer | `enabled = true`，`runs = 200` | 影响 gas 而非语义 |
| fuzz | `runs = 256` | 审计级执行需显式 `--fuzz-runs 10000` |
| invariant | `runs = 256`，`depth = 48` | 同上 |
| `fs_permissions` | `read-write` on `./` | 测试可读写工作区，注意脚本副作用 |
| 依赖 | OZ `5.0.2`、chainlink-ccip `1.6.1`、forge-std（submodule 声明） | **M0 未安装** |

---

## 8. 漂移检测程序（每次测试运行前后各执行一次）

```powershell
$repo = '<审计工作区>\03-sdl-ccip'
$git  = 'C:\Users\Administrator\AppData\Local\GitHubDesktop\app-3.5.12\resources\app\git\cmd\git.exe'
# 若 GitHub Desktop 升级，用下面一行重新定位：
# $git = (Get-ChildItem "$env:LOCALAPPDATA\GitHubDesktop" -Filter git.exe -Recurse | Select-Object -First 1).FullName

& $git -C $repo rev-parse HEAD          # 期望 0fa34a20170b5ae052d8abe20dfd302d055ec251
& $git -C $repo status --porcelain=v1   # 期望空（M3 起允许出现 src_fixed/ 与测试目录）

Get-ChildItem "$repo\src" -Filter *.sol | ForEach-Object {
  '{0}  {1}' -f (Get-FileHash $_.FullName -Algorithm SHA256).Hash.ToLower(), $_.Name
}
# 输出须与第 6 节 #1–#4 完全一致，否则中止
```

**判定**

1. HEAD 不一致 → 范围失效，重开 M0 基线。
2. `src/` 任一 sha256 偏离 → **立即中止**，检查是否有工具自动 `forge fmt` / 编辑器格式化写入。
3. `foundry.toml`、`remappings.txt` 偏离 → 编译语义可能变化，重新校准第 7 节后再测。

---

## 9. 双轨命名与目录约定（M2 起落地）

| 项 | 约定 |
|---|---|
| 目录 | `test/_holds/`（性质断言）与 `test/_poc_/`（攻击复现），M1 已建立；**放在 `test/` 下**是为了让 forge 默认 `test = "test"` 直接收集，从而**零修改 `foundry.toml`** |
| 命名 | `HOLD-<I-xx>-<short>.t.sol`、`POC-<TM-xx>-<short>.t.sol` |
| 预期色 | `_holds` → 现状 **RED**（性质未成立）；`_poc_` → 现状 **GREEN**（攻击成功） |
| 修复后 | `_holds` 转 GREEN、`_poc_` 转 RED；两轨同时翻转才算修复有效 |
| src 只读 | 两轨测试只继承/调用/断言，不修改 `src/`；辅助合约放测试目录 |
| 基线漂移 | 每轮测试前后执行第 8 节脚本，`src/` 哈希变动即作废该轮结果 |
| 修复落点 | M3 只写 `src_fixed/`，与 `src/` 并存形成对照，不原地改 |

---

## 10. 数据与证据规则

1. 所有结论必须能指到 `文件:行号`（基线 commit 下的行号），并可用第 8 节脚本复现。
2. 运行时事实 > 源码注释：注释与实现冲突时以代码为准，冲突本身登记为观察项。
3. 文档（README/WHITEPAPER/verification）只用于理解意图，不作为"已实现"的证据。
4. 假设、已验证事实、修复状态三者分开记录，不混写在同一段落。
5. 历史审计产物（第 4.1 节）不得出现在任何证据链中，包括"已知问题"式引用。

---

## 11. ChangeLog

| 日期 | 版本 | 变更 | 变更人 |
|---|---|---|---|
| 2026-12-04 | v0 | 初版：锁定 `0fa34a2`，建立 12 行哈希基线、18 条禁读清单、双轨约定 | M0 |
| 2026-12-04 | v0.1 | M1 落地：双轨目录改为 `test/_holds/`、`test/_poc_/`（免改 `foundry.toml`）；依赖按 `foundry.lock` 钉死 rev 安装（forge-std `eb980e1`、OZ `dbb6104`(v5.0.2)、chainlink-ccip `bbab060`、ds-test `cd98eff`） | M1 |
| 2026-12-04 | v0.2 | M2 启用可写目录 `10-m2/`（证据收口与合并分析）；产出 `M1-findings-merged.md` | M2 |

---

## 12. 相关文档

- [`M0-task-card.md`](M0-task-card.md) — 阶段目标、红线、交付验收
- [`threat-model-v0.md`](threat-model-v0.md) — 信任边界、攻击面假设 TM-01…TM-20
