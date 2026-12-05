# 范围与授权声明

## 1. 委托与授权

| 项 | 内容 |
| --- | --- |
| 委托方 | 项目负责人（YG） |
| 执行方 | 审计员 / 审计团队（本地执行） |
| 授权形式 | 委托方直接指派，本文件即为授权凭据 |
| 目标 | 本地克隆副本 `D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge` |
| 授权动作 | 静态源码审计、本地链上复现、不变量测试、修复建议与回归验证 |
| 明确不含 | 对任何真实部署合约发起交互或攻击、接触任何真实私钥/助记词、对第三方服务做压力或探测 |

本审计为**代码层面的安全评估**。所有被审对象均视为委托方控制的测试样本，产出面向委托方内部使用。

## 2. 代码基线

| 项 | 值 |
| --- | --- |
| 仓库来源 | 公开上游 `rsksmart/tokenbridge`（仅记录，本阶段不拉取、不推送） |
| HEAD commit | `29f0ac0f93a9bb49e90d7cebae614e1236864fec` |
| 分支 | `master`（与 `origin/master` 一致） |
| 版本描述 | `v3.0.1-Pre-25-g29f0ac0` |
| 受控文件数 | 304（其中 `.sol` 合约源码 84 个） |
| 工作区状态 | 干净（未跟踪文件 0、已忽略文件 0 变更） |

后续所有结论必须能回溯到该 commit。若基线发生位移，须重开 M0 更新 `00-m0/baseline.md`。

## 3. 审计范围（In Scope）

| 路径 | 定位 | 说明 |
| --- | --- | --- |
| `bridge/contracts/Bridge/` | 主桥合约（含 `IBridgeV3`） | 入金/出金、事件、签名验证 |
| `bridge/contracts/Federation/` | 联邦者投票合约 | 多签阈值、事件确认 |
| `bridge/contracts/AllowTokens/` | 代币白名单/限额 | 每日限额、映射关系 |
| `bridge/contracts/SideToken/`、`SideTokenFactory/` | 侧链代币与工厂 | 代币铸造与映射 |
| `bridge/contracts/MultiSigWallet.sol` | 多签钱包 | 治理入口 |
| `bridge/contracts/Proxies.sol` | 代理与 ProxyAdmin | 升级面 |
| `bridge/contracts/lib/` | `LibEIP712`、`LibUtils` | 签名域与工具库 |
| `bridge/contracts/interface/` | 接口定义 | 仅作上下文 |
| `bridge/deploy/`、`bridge/hardhat/` | 部署与网络参数 | 仅作上下文，不单独出漏洞项 |

## 4. 范围外（Out of Scope）

1. `federator/`：本克隆未包含该目录（`Dockerfile` 与 `README.md` 引用了它）。缺省不纳入，待委托方裁定。
2. 前端 dapp（仓库外的 `tokenbridge-ui`）。
3. `bridge/contracts/zeppelin/` 第三方库（默认按上游可信处理，仅在调用方式出问题时回溯）。
4. `bridge/deployments/`、`bridge/deployed/` 中的历史部署记录与地址表。
5. CI 配置（`.github/workflows/`、`.circleci/`）与云端编排（`.aws/`）的配置安全。
6. 依赖供应链与 npm 包本身的安全性。

## 5. 执行边界

1. 一切复现仅在本地 hardhat 网络或本地私有链进行；不接主网、不接公共 RPC。
2. 私钥仅使用测试用固定私钥（hardhat 默认账户），不引入任何真实密钥。
3. 不在仓库内留下任何明文凭据；如需示例值，统一占位符化。
4. 仅修改审计专属目录；`bridge/` 源码在 M0..M3 期间保持只读，修复版另存 `src_fixed/`。

## 6. 产出与保密

| 项 | 规定 |
| --- | --- |
| 产物目录 | `00-m0/` `10-m2/` `20-m3/` `30-report/` `src_fixed/` `test/` |
| 保密等级 | 内部资料，不对外分发；`_baseline/secret-scan.txt` 含掩码样例，按内部件管理 |
| 脱敏要求 | 报告与清单中不出现真实链上地址、密钥、API Key、生产 IP；统一占位符 `[ADDR_*]` `[REDACTED_*]` `[TARGET_IP]` |
| 交付形态 | 结构化 Markdown + 可复现脚本 + 双轨测试（`_holds` / `_poc_`） |

## 7. 变更控制

任何扩大范围的请求（新增目录、接入真实网络、延伸到联邦者侧）须由委托方书面确认后，追加到本文件第 3/4 节并记录日期。

---

审计员 · 2026-12-05
