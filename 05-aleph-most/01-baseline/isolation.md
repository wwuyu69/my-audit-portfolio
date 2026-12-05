# 防污染隔离规则记录 — `05-aleph-most`

本文件记录审计期间的隔离红线、执行机制与自查证据。所有规则对 M0–M4 全程有效。

## 1. 允许访问的路径（白名单）

| 路径 | 权限 | 用途 |
|---|---|---|
| `D:\2024\2026ym\DSH\sj\05-aleph-most\` | 读 / 写（工作台目录） | 本次唯一审计对象 + 工作台 |
| `D:\2024\2026ym\DSH\sj\templates\` | **只读** | 公共模板库（当前仅 `foundry-invariant-kit/`），用于 M2 结构复用 |

## 2. 绝对禁止访问的路径（红线）

| 路径 | 说明 |
|---|---|
| `D:\2024\2026ym\DSH\sj\my-audit-portfolio\` | 历史作品集仓库 |
| `D:\2024\2026ym\DSH\sj\01-cross-ping\` | 历史审计项目 |
| `D:\2024\2026ym\DSH\sj\02-boss-bridge\` | 历史审计项目 |
| `D:\2024\2026ym\DSH\sj\03-sdl-ccip\` | 历史审计项目 |
| `D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge\` | 历史审计项目 |
| `D:\2024\2026ym\DSH\sj\_review\` | 非本次授权目录 |

红线含义：不读取、不枚举、不统计、不引用、不以其内容作为本项目的模板或措辞来源。M0 期间除下文第 5 节的"目录元数据快照"外，无任何访问动作。

## 3. 仓库防污染规则

- **R1 工作台不入库**：`00-m0/`、`10-m2/`、`20-m3/`、`30-report/`、`src_fixed/`、`test/_poc_/`、`test/_holds_/`、`tools/`、`_audit_tmp/` 全部通过 `.git/info/exclude` 屏蔽。
- **R2 不动受控文件**：不修改 `.gitignore`、`Makefile`、`package.json`、`Cargo.toml` 等受版本控制文件；所有忽略规则写在本地 `.git/info/exclude`，避免基线漂移。
- **R3 不提交**：M0–M4 全程不执行 `git add` / `git commit` / `git push`，不新建分支、不改 tag、不动 submodule（`.gitmodules` 为空，当前无子模块）。
- **R4 构建产物隔离**：不执行构建，故不产生 `target/`、`node_modules/`、`eth/artifacts/`、`eth/cache/`；若后续阶段必须构建，产物只允许落在上述已被 `.gitignore` 覆盖的目录，并优先使用 `CARGO_TARGET_DIR`、`npm ci --prefix` 指向 `_audit_tmp/`。
- **R5 PoC 唯一落点**：任何验证代码只能写入 `test/_poc_/`（按 `eth/`、`azero/` 分子目录）或 `10-m2/invariant/`；不得写进 `eth/test/`、`azero/contracts/tests/`、`e2e-tests/src/test/` 等自带测试目录，避免与上游测试混淆。
- **R6 挂起假设隔离**：未经验证的猜想只进 `test/_holds_/`，标注"未验证"标记，禁止提前写入报告正文。
- **R7 修复件隔离**：修复补丁一律以副本存于 `src_fixed/`，命名 `<原路径相对路径>__<一句话意图>.patch`，绝不直接改原文件。
- **R8 临时文件**：`_audit_tmp/` 允许自由读写，M4 结束时整体清理；禁止在系统临时目录留下含敏感值的中间文件。
- **R9 只读优先**：除工作台目录外，对任何项目文件只做读取；`evidence/raw/` 下保存的是命令原始输出，不做二次编辑（脱敏只在其派生报告中完成）。

## 4. 敏感信息处理规则

- **S1**：`devnet-*` 下的密钥材料（`p2p_secret`、`jwtsecret`、`keystore/*`、`geth_password.txt`）仅登记路径，不读取正文，不复制，不计算内容哈希，不在报告中引用任何字节。
- **S2**：报告中出现的任何候选密钥/助记词/令牌，一律 `<REDACTED>`；扫描工具的原始输出本身即掩码输出，不落盘明文。
- **S3**：真实生产环境地址（主网/测试网合约地址、RPC 端点、节点 IP）在报告中以 `TOKEN_ADDR` / `RPC_URL` / `NODE_IP` 占位符替换。
- **S4**：`cfg/*.json`、`azero/env/*.json` 视为"部署配置"，仅可读取结构字段名，不可外传取值。
- **S5**：报告与文件中禁止出现任何工具痕迹或协作方身份表述，统一使用"审计员 / 安全团队"第一人称。

## 5. 红线遵守的自查证据（M0 执行时采集）

采集方式：仅对兄弟目录取目录级元数据（名称、时间戳），不进入目录、不读取任何文件。

| 目录 | LastWriteTime | CreationTime |
|---|---|---|
| `my-audit-portfolio` | 2026-12-05 13:34:13 | 2026-12-03 20:40:10 |
| `01-cross-ping` | 2026-12-03 19:15:19 | 2026-12-03 19:15:15 |
| `02-boss-bridge` | 2026-12-03 22:35:29 | 2026-12-03 19:16:08 |
| `03-sdl-ccip` | 2026-12-04 20:46:56 | 2026-12-03 19:18:11 |
| `04-rsk-tokenbridge` | 2026-12-05 03:55:40 | 2026-12-03 19:18:21 |
| `05-aleph-most` | 2026-12-03 19:26:31 | 2026-12-03 19:23:28 |

结论：五个受保护目录的最后写入时间均早于本次会话（会话起点 2026-12-05 14:11），本次审计未产生任何对上述目录的写入；读取侧未执行 `Get-ChildItem` 递归、未做 glob 匹配、未做内容检索，命令历史中不存在指向这些路径的读取调用。

## 6. 校验方式（委托人可复现）

```powershell
# 1) 工作台是否被 Git 感知（应为空输出）
& 'D:\Git\cmd\git.exe' -C 'D:\2024\2026ym\DSH\sj\05-aleph-most' status --porcelain=v1 --untracked-files=all

# 2) 基线是否仍然一致（应与 baseline-lock.md 相同）
& 'D:\Git\cmd\git.exe' -C 'D:\2024\2026ym\DSH\sj\05-aleph-most' rev-parse HEAD 'HEAD^{tree}'

# 3) 工作台路径是否确实被本地忽略
& 'D:\Git\cmd\git.exe' -C 'D:\2024\2026ym\DSH\sj\05-aleph-most' check-ignore -v 00-m0/M0-task-card.md
```
