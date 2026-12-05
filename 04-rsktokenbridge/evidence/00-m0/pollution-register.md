# 污染源登记表（M0）

> 纪律：本表**只登记路径与体量，不读取内容**。登记目的是防止后续阶段把生成物、历史记录或项目自带验证手段当成源码事实。

## 1. 总览

| 类别 | 路径 | 文件数 | 体量 | 采信度 | 处置 |
| --- | --- | --- | --- | --- | --- |
| 预扁平化源码 | `bridge/flatten/` | 7 | 297,817 B | 低（快照，可能过期） | 只读留档，禁作事实源 |
| ABI 生成物 | `bridge/abi/` | 16 | 168,333 B | 低（编译产物） | 只读，禁作事实源 |
| 历史部署记录（hardhat-deploy） | `bridge/deployments/` | 103 | 11,167,135 B | 低（含 `solcInputs` 全量源码快照） | 不读；仅记录网络名清单 |
| 历史部署地址 | `bridge/deployed/` | 5 | 3,973 B | 低 | 不读；地址不引用 |
| 生产地址表 | `docs/ContractAddresses.md` | 1 | — | 低 | 不引用，报告中占位符化 |
| 项目自带测试（JS） | `bridge/test/` | 10 | 345,464 B | 中（行为线索，非结论） | 不读；M2 需要时按需精读并标注 |
| 测试用合约 | `bridge/contracts/test/` | 10 | 13,145 B | 中（mock/harness） | 不读；M1 测绘时登记角色 |
| 部署脚本 | `bridge/deploy/` + `deploy.sh` | 20 | 39,768 B | 中（上下文） | M2 前不读 |
| 网络/辅助脚本 | `bridge/hardhat/` | 16 | 29,252 B | 中（上下文） | 不读 |
| 自带静态分析状态 | `bridge/slither.db.json` | 1 | 36,490 B | 低（历史分析残留） | 不读，避免先验干扰 |
| 静态分析配置 | `bridge/slither.config.json`、`crytic-config.json` | 2 | 227 B | 中 | 已读（仅配置） |
| CI 流水线 | `.github/workflows/`、`.github/dependabot.yml`、`.circleci/config.yml` | 6 | 8,840 B | 低 | 不读 |
| 云端编排 | `.aws/testnet.json` | 1 | 747 B | 低 | 仅做字段结构侦察，无凭据 |
| 依赖锁 | `bridge/package-lock.json` | 1 | 1,391,078 B | 高（基线锁） | 锁定，禁止修改 |
| 工具链配置 | `bridge/.solcover.js`、`.solhint.json`、`waffle.json`、`.prettierrc.json`、`.nvmrc` | 5 | — | 高 | 已读（仅配置） |

## 2. 逐条说明

### P1 `bridge/flatten/`(7 个 .sol)

`AllowTokens.sol`、`Bridge.sol`、`Federation.sol`、`Proxies.sol`、`ProxyAdmin.sol`、`SideToken.sol` 及 `.gitignore`。
由 `npm run flatten`（waffle flatten）产出，是把 import 展开后的单文件副本。
**风险**：与 `bridge/contracts/` 的当前实现可能不一致；若误用会得到"审计了旧版代码"的结论。
**规则**：M1 起一律以 `bridge/contracts/` 为准，`flatten/` 不参与行号引用。

### P2 `bridge/abi/`(16 个 .json)

`hardhat.config.js` 中 `abiExporter.runOnCompile = true, clear = true`，即每次编译都会重写整个目录。
**风险**：属生成物，且会在 M1 编译时被自动覆盖（覆盖是预期行为，不算污染）。
**规则**：M0 已记录哈希状态由 Git 保证；若编译后 `abi/` 变化，只在 `_audit_cache/` 记录 diff，不回滚、不提交。

### P3 `bridge/deployments/`(103 个文件，6 个网络)

`bsctestnet`、`kovan`、`rinkeby`、`rsktestnet`、`rsktestnetbsc`、`rsktestnetrinkeby`、`sepolia` 等目录，含各合约部署 JSON 与 `solcInputs/`（完整源码输入快照）。
**风险**：`solcInputs` 是历史编译输入，等同于旧版源码副本；直接读会与当前源码混淆。
**规则**：不读；报告中只允许出现网络名，不允许出现地址。

### P4 `bridge/test/`(10 个 JS) 与 `bridge/contracts/test/`(10 个 .sol)

项目自带测试：`Bridge_test.js`、`Federation_test.js`、`Bridge_upgrade_test.js`、`MultiSig_test.js`、`AllowTokens_test.js`、`SideToken*_test.js`、`LibUtils_test.js`、`utils.js`；测试合约含 mock 代币与 `LibUtilsHarness`。
**风险**：自带用例覆盖到的路径容易形成"已经测过"的错觉；`utils.js` 里的辅助断言也可能预设了错误前提。
**规则**：M2 需要交叉验证时再精读，且必须在发现项中标注"项目自带用例断言为 X，本审计判定为 Y"。

### P5 `bridge/slither.db.json`(36 KB)

Slither 的持久化状态库，可能记录了历史 detector 命中。
**风险**：先验污染——直接看会把注意力锁死在别人扫过的地方，也可能被误报带偏。
**规则**：本审计默认独立建模；仅在 M4 报告完成后的"交叉核对"环节才允许读取，且需在报告中注明。

### P6 `docs/`(2 项)

`ContractAddresses.md`（各网络真实部署地址）与 `docs/images/token-bridge-diagram.png`（架构图）。
**规则**：架构图可作理解辅助；地址表不引用，报告统一 `[ADDR_*]`。

### P7 `.aws/testnet.json`(747 B)

字段结构侦察结果：`executionRoleArn`、`family`、`networkMode`、`requiresCompatibilities`、`cpu`、`memory`、`containerDefinitions` —— 属 ECS 任务定义形态，**未发现凭据字段**。
**规则**：不进入任何报告正文；`executionRoleArn` 中的账号标识属基础设施信息，一律脱敏。

### P8 CI 与依赖锁

CI（`slither.yml`、`codeql-analysis.yml`、`testnet.yml`、`dependabot.yml`、`.circleci/config.yml`）不构成本次审计输入。
`bridge/package-lock.json`（`lockfileVersion 2`，2133 个 `node_modules/` 条目）是复现基线：**禁止 `npm install` 之外任何改写**；如需锁定，使用 `npm ci`。

## 3. 仓库内"自带旧审计报告"排查结论

按文件名对 304 个受控文件做过关键词筛查（`audit`/`report`/`pentest`/`findings`/`review`/`审计`/`漏洞`/`CVE`），命中项全部为无关的同名子串，**未发现任何自带审计报告、渗透记录或第三方评估文档**。

## 4. M1 起的前置动作

1. 编译、测试一律在 `_audit_cache/` 留日志，便于回放。
2. 首轮编译后立即比对 `bridge/abi/`、`bridge/artifacts/` 的 diff，确认无源码侧漂移。
3. 任何引用 `flatten/`、`deployments/solcInputs/`、`slither.db.json` 的行为，视为违规，须在报告中说明理由。

---

审计员 · 2026-12-05
