# 防污染与隔离规则（M0 冻结版）

本文件是本次审计的纪律基线。任何阶段、任何脚本、任何临时命令，都不得越过这里写下的边界。

## 1. 隔离红线（绝对禁止）

| 编号 | 禁止对象 | 原因 | 违规后果 |
| --- | --- | --- | --- |
| R1 | `D:\2024\2026ym\DSH\sj\my-audit-portfolio` | 历史作品集仓库，属另一审计线的成果库 | 立即停止，回滚一切写入 |
| R2 | `...\sj\01-cross-ping`、`02-boss-bridge`、`03-sdl-ccip`、`05-aleph-most` | 其他项目审计现场，交叉污染会串案 | 同上 |
| R3 | `...\sj\_review` | 复盘/评审资料，非本项目输入 | 同上 |
| R4 | 任何真实私钥、助记词、交易所 API Key、生产环境凭据 | 与审计目标无关，接触即风险 | 一律不读、不复制、不打印 |
| R5 | 公网节点（RSK/ETH 主网 RPC、Infura、Etherscan 写接口） | 本阶段为纯本地静态勘察 | 不发起请求 |

## 2. 白名单（可读）

| 编号 | 允许路径 | 权限 |
| --- | --- | --- |
| W1 | `D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge\**`（除 R1–R5 与下文污染源） | 读写（写入仅限审计目录） |
| W2 | `D:\2024\2026ym\DSH\sj\templates\**` | 只读（公共模板库，唯一允许的外部目录） |
| W3 | `%TEMP%` 下的临时脚本 | 读写，用完即弃 |

> 说明：为定位项目路径，M0 期间对父目录 `...\sj\` 做过一次**仅列目录名**的枚举。除此之外未进入任何红线目录，未读取其中任何文件。

## 3. 写入矩阵

| 目录 | 允许写入 | 说明 |
| --- | --- | --- |
| `00-m0/` | 是 | 任务卡、范围、基线、登记表 |
| `10-m2/` | 是 | 测绘与发现项 |
| `20-m3/` | 是 | PoC 与修复验证 |
| `30-report/` | 是 | 报告草稿与定稿 |
| `src_fixed/` | 是 | 修复补丁副本（不覆盖 `bridge/contracts/`） |
| `test/_poc_/`、`test/_holds_/`、`test/kit/` | 是 | 双轨测试 |
| `_quarantine/` | 是 | 隔离物登记（只登记路径，不移入原件） |
| `_audit_cache/` | 是 | 编译缓存、日志、临时脚本 |
| `bridge/**` | **否**（仅三类忽略项例外） | 见第 4 节 |
| `.git/`（除 `info/exclude`） | 否 | 不动历史、不动 refs、不提交 |

## 4. 被审目录的唯一例外

`bridge/` 下只允许产生 Git 已忽略的三类构建产物，且必须在 `bridge/.gitignore` 覆盖范围内：

- `bridge/node_modules/`（安装依赖）
- `bridge/artifacts/`、`bridge/cache/`（编译产物）
- `bridge/coverage/`、`bridge/coverage.json`（覆盖率运行）

其余任何文件一律不改：不改源码、不改测试、不改 `package.json`、不改 `package-lock.json`、不改 `hardhat.config.js`。

## 5. 审计产物不入库

已向本地元数据 `.git/info/exclude` 追加排除块（**未触碰受控的 `.gitignore`**，因为它本身是被审快照的一部分）：

```
# ==== audit workspace temp exclude (local only, never committed) ====
/00-m0/  /10-m2/  /20-m3/  /30-report/  /src_fixed/
/test/_poc_/  /test/_holds_/  /test/kit/  /_quarantine/  /_audit_cache/
```

验证：`git status --porcelain --untracked-files=all` 输出为空；`git check-ignore -v` 可逐条命中。

## 6. 污染源处置规则

1. **只登记，不采信**：`bridge/flatten/`、`bridge/abi/`、`bridge/deployments/` 均为生成物，可能与源码不同步；源码事实只以 `bridge/contracts/` 当前文本为准。
2. **自带测试不当证据**：`bridge/test/*.js` 与 `bridge/contracts/test/*.sol` 是项目自身的验证手段，其断言不代表审计结论；不得以"项目测试已通过"豁免任何疑点。
3. **自带静态分析状态不看**：`bridge/slither.db.json` 属历史分析状态，可能把注意力引偏，M0 已登记但不读取。
4. **地址表不引用**：`docs/ContractAddresses.md` 与 `bridge/deployments/**` 含真实链上地址，报告中统一占位符化。
5. **原件不移入隔离区**：`_quarantine/` 只放登记表与哈希，避免破坏仓库可复现性。

## 7. 执行纪律

1. 每条命令先确认工作目录，禁止 `cd` 到红线目录。
2. 输出到终端的内容也要脱敏：命令回显里不允许出现明文密钥；扫描类脚本一律走掩码。
3. 一次一个阶段的产物，跨阶段引用必须带 commit 与文件:行号。
4. 发现越界立即停手，写 `00-m0/incident-*.md` 记录时间、命令、影响面，再请示。

## 8. 自证方式

| 证据 | 位置 |
| --- | --- |
| 命令历史只落在两个目录 | 本会话工具调用记录 |
| 审计前后工作区哈希 | `00-m0/_baseline/hashes.txt` |
| 工作区纯净证明 | `00-m0/_baseline/git-status-clean.txt`、`git-status-post-exclude.txt` |
| 脱敏扫描 | `00-m0/_baseline/secret-scan.txt` |

---

审计员 · 2026-12-05
