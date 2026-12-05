# 基线记录（Baseline Lock）

> 基线即证据锚点。后续任何发现项都必须能回溯到本文件的 commit 与文件哈希。

## 1. 代码基线

| 项 | 值 |
| --- | --- |
| HEAD commit | `29f0ac0f93a9bb49e90d7cebae614e1236864fec` |
| 短哈希 | `29f0ac0` |
| 分支 | `master`（跟踪 `origin/master`，无 ahead/behind） |
| 版本描述 | `v3.0.1-Pre-25-g29f0ac0` |
| HEAD 提交时间 | 2026-01-13 16:58:48 -03:00 |
| HEAD 提交说明 | `Merge pull request #421 from rsksmart/bbp` |
| 最近标签 | `v3.0.1-Pre`、`v3.0.1`、`v3.0.0-beta.4` 等 10 个 |
| 远端 | `origin = https://github.com/rsksmart/tokenbridge.git`（只记录，未 fetch / 未 push） |
| 受控文件 | 304 |
| 合约源文件 | 84 个 `.sol`（`bridge/contracts/**`） |
| 仓库对象体量 | `.git` 约 13.9 MB（单 packfile） |

## 2. 工作区状态

| 检查项 | 结果 |
| --- | --- |
| `git diff --stat HEAD` | 空 |
| `git diff --cached --stat` | 空 |
| `git ls-files -m`（已修改的受控文件） | 空 |
| `git ls-files -o --exclude-standard` | 空 |
| `git status -sb` | `## master...origin/master`（无文件条目） |
| `git stash list` | 空 |
| HEAD 树条目数 | 304（与受控文件数一致） |
| 忽略项 | 仅审计目录（`00-m0/`、`10-m2/`、`20-m3/`、`30-report/`、`src_fixed/`、`test/`、`_quarantine/`、`_audit_cache/`） |

> 判读：受控内容与 HEAD 完全一致，工作区零漂移。未跟踪文件全部落在审计目录，且已被本地 `.git/info/exclude` 排除，因此不构成污染。

## 3. 依赖锁状态

| 项 | 值 |
| --- | --- |
| 锁文件 | `bridge/package-lock.json`（受控） |
| `lockfileVersion` | 2 |
| 锁内包条目 | 2133 |
| 体量 | 1,391,078 B |
| SHA-256 | `C45FEA0D0054AAA4896ABC312F3A331C551FA001FE9ECCD00A843BC7A9B8C34D` |
| 状态 | 未修改；`node_modules/` 不存在（依赖尚未安装） |
| 复现策略 | M1 使用 `npm ci`（严格依锁安装），不执行 `npm install` 造成的锁改写 |

其它受控配置的哈希见 `_baseline/hashes.txt`：

| 文件 | SHA-256 前 16 位 | 体量 |
| --- | --- | --- |
| `bridge/package.json` | `D067DC96171642D2` | 2,532 B |
| `bridge/hardhat.config.js` | `B51AA92C709383BC` | 12,480 B |
| `bridge/.nvmrc` | `35524D0B093E2605` | 5 B |
| `crytic-config.json` | `6440E65B4DAEB81E` | 25 B |
| `bridge/slither.config.json` | `7A1CB1C781C7641D` | 202 B |
| `.gitignore` | `9E34F5D4C9EF4FD8` | 142 B |
| `bridge/.gitignore` | `133096AEC4913A60` | 890 B |

## 4. 编译工具链版本

| 组件 | 版本 / 说明 |
| --- | --- |
| 操作系统 | Windows NT 10.0.19041.0 |
| 编译器 | `solc 0.8.9`（由 hardhat 编译管线按需下载，未全局安装） |
| EVM 目标 | `istanbul`；优化器 `enabled, runs=200` |
| 构建框架 | `hardhat ^2.9.3`（`hardhat-deploy ^0.9.24`、`hardhat-abi-exporter ^2.2.1`、`hardhat-gas-reporter ^1.0.6`、`solidity-coverage ^0.7.20`、`truffle5` 插件栈） |
| Node（仓内要求） | `16`（`engines.node=16`，`.nvmrc=16.14`） |
| Node（本机现状） | `v22.22.3` |
| npm | `10.9.8` |
| Git | `2.56.1.windows.2`（`D:\Git\cmd\git.exe`，未加入 PATH，需全路径调用） |
| Python | `3.8.6`（本次审计未使用） |
| foundry / forge | 未安装 |
| 本地链 | 未启动（`ganache-cli` 由 `npm run ganache` 拉起，端口 8545 / 镜像链 8546） |

### 版本风险

1. **Node 主版本不符**：仓内要求 16.x，本机默认 22.x。hardhat 2.9.x 与 Node 22 组合可能出现编译缓存/插件加载差异。M1 首日必须切换到 16.14 或使用容器，切换后再做一次编译基线比对。
2. **solc 0.8.9 为上限版本**：`hardhat.config.js` 注释明确"max supported by hardhat"，不可随手升级，否则字节码与部署产物不可比。
3. **solc 包未锁在锁文件内**：hardhat 编译时会下载 `solc-js 0.8.9`，需在首轮编译后把下载版本记入 `_audit_cache/`。

## 5. 基线快照文件清单

| 文件 | 内容 |
| --- | --- |
| `_baseline/git-head.txt` | HEAD 全哈希、分支、describe |
| `_baseline/git-log.txt` | 最近 20 条提交（hash / 时间 / 作者 / 摘要） |
| `_baseline/git-remote.txt` | 远端、本地分支、标签 |
| `_baseline/git-status-clean.txt` | 首次 status 快照（此时审计目录已建立，含 2 条自身产物，仅作时序留痕） |
| `_baseline/git-status-ignored.txt` | 含忽略项的 status 快照 |
| `_baseline/git-status-post-exclude.txt` | 追加排除规则后的 status（空 = 纯净） |
| `_baseline/git-baseline-verification.txt` | 以 HEAD 为参照的 7 项完整性验证 |
| `_baseline/tracked-manifest.txt` | 304 个受控文件全清单 |
| `_baseline/file-tree-top2.txt` | 受控文件树快照 |
| `_baseline/ignore-snapshot.txt` | 两级 `.gitignore` 原文 |
| `_baseline/tool-versions.txt` | 工具链版本 |
| `_baseline/hashes.txt` | 关键文件 SHA-256 与锁文件信息 |
| `_baseline/secret-scan.txt` | 分级脱敏扫描结果（全掩码） |
| `_baseline/tool-trace-scan.txt` | 用词扫描结果 |
| `_baseline/scan-secrets.ps1` | 凭据扫描脚本（可复跑） |
| `_baseline/scan-tool-traces.ps1` | 用词扫描脚本（可复跑） |

## 6. 复核方式（任何人可重跑）

```powershell
$git = 'D:\Git\cmd\git.exe'; $root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
& $git -C $root rev-parse HEAD               # 应得 29f0ac0f93a9bb49e90d7cebae614e1236864fec
& $git -C $root status -sb                   # 应仅输出 ## master...origin/master
& $git -C $root diff --stat HEAD             # 应为空
Get-FileHash "$root\bridge\package-lock.json" -Algorithm SHA256
```

## 7. 操作事故与恢复记录

### 7.1 批量转码越界（M0 阶段，已闭环）

| 项 | 内容 |
| --- | --- |
| 时间 | 2026-12-05 03:43（本地） |
| 现象 | 为统一文档编码而做的一次批量转码，误将 BOM 写入 17 个仓库根层受控文件（`.gitignore`、`README.md`、`Dockerfile`、`.aws/testnet.json`、`.github/**`、`.circleci/config.yml` 等），`git status` 出现 17 条 `M`。 |
| 根因 | PowerShell 5.1 下 `Get-ChildItem -LiteralPath ... -Recurse -Include *.md,*.txt` 的 `-Include` 未生效，过滤退化为"全部文件"，转码范围因此超出预期。 |
| 影响面 | 仅文件首字节多出 3 字节 BOM；无内容改写、无删除。`bridge/` 与 `docs/` 未被波及。 |
| 处置 | `git checkout -- .` 从索引（与 HEAD 一致）恢复全部 17 个文件。 |
| 恢复校验 | `git status --porcelain --untracked-files=all` 为空；`git diff --stat HEAD` 为空；`bridge/package-lock.json` 哈希仍为 `C45FEA0D…8C34D`，`.gitignore` 仍为 `9E34F5D4…20357`。 |

### 7.2 同类事故二次发生（M1 阶段，已闭环）

| 项 | 内容 |
| --- | --- |
| 时间 | 2026-12-05 04:05（本地） |
| 现象 | M1 文档编码统一时再次越界：`-Filter *.md` 搭配 `-Recurse` 命中仓库根层 3 个受控文档（`README.md`、`SECURITY.md`、`.github/pull_request_template.md`），BOM 被写入。 |
| 根因 | 转码范围以「排除表」定义（排除 `bridge`/`docs`/`.git`），而非以「审计目录白名单」定义；根层受控文档不在排除项内，因此被纳入。与 7.1 属同类错误的不同触发路径。 |
| 影响面 | 3 个文件首部多出 3 字节 BOM，无内容改写；`bridge/` 与 `docs/` 未受影响。 |
| 处置 | `git checkout -- README.md SECURITY.md .github/pull_request_template.md` 恢复。 |
| 恢复校验 | `git status` 为空、`git diff --stat HEAD` 为空；`bridge/package-lock.json` 与 `.gitignore` 哈希与基线一致。 |
| 加固 | 1) 转码改为**白名单目录枚举**（`00-m0`/`10-m2`/`20-m3`/`30-report`/`src_fixed`/`test`/`_quarantine`/`_audit_cache`）；2) 执行前先打印命中清单并核对根路径；3) `.git/info/exclude` 中 `/test` 三条合并为 `/test/`。 |

### 7.3 本文件被写空后重建（M1 阶段，已闭环）

| 项 | 内容 |
| --- | --- |
| 时间 | 2026-12-05 04:08（本地） |
| 现象 | 追加 7.2 小节的脚本因 `-replace` 参数解析异常报错，后续 `WriteAllText` 收到未赋值的 `$null`，本文件被截断为 0 字节。 |
| 影响面 | 仅本文件；`_baseline/` 下的原始快照与哈希均未受影响，`bridge/` 与 `docs/` 无变化。 |
| 处置 | 依据本轮采集的原始输出（HEAD、status、锁文件哈希、工具链版本）整篇重建，章节结构保持不变，新增 7.3 自述。 |
| 恢复校验 | 重建后 `git status` 仍为空；文中引用的 commit、哈希、文件数与 `_baseline/` 快照一致。 |
| 加固 | 任何写文件操作前，先断言目标变量非空（`if (-not $content) { throw }`）；文本替换改用 `Substring` + `LastIndexOf` 等确定性操作，不用多参数 `-replace`。 |

### 7.4 批量转码第三次越界（M2 阶段，已闭环）

| 项 | 内容 |
| --- | --- |
| 时间 | 2026-12-05 04:10（本地） |
| 现象 | 归档日志后做文档转码时，`-Include *.md,*.js,*.txt` 再次被 PS 5.1 忽略，范围扩张到 `_audit_cache` 全目录（含 `hh/node_modules`），导致 33,947 个文件被写入行首 BOM。 |
| 影响面 | 仅 `_audit_cache` 下文件（依赖树、产物、日志）；`bridge/`、`docs/` 与审计文档目录均未受影响。 |
| 处置 | 立即终止任务，以「剥离行首 EF BB BF」的逆操作还原全部 33,947 个文件；随后重跑双轨用例做环境完整性回归。 |
| 恢复校验 | 回归结果 9 passing / 0 failing，与事故前一致；`git status` 仍为空。 |
| 加固 | 停止任何「按扩展名批量转码」的做法；文档编码统一改为**显式文件清单**逐项处理，仅在确认为文本文件时执行。 |

上述四次事故均为过程性问题，均在当轮闭环；基线 `29f0ac0` 自始至终未发生任何源码侧漂移，被审目录未被写入。

---

审计员 · 2026-12-05
