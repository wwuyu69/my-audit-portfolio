# M0 — 授权边界与范围收敛（02-boss-bridge / Cyfrin 审计练习项目）

> 里程碑：M0（授权边界 + 范围收敛）+ M1 前半（威胁模型、候选不变式）
> 审查目标：`L1BossBridge` 及其 L1 侧配套合约
> 本文件不含漏洞细节与利用代码，仅记录基线、范围与信任假设

## 1. 授权边界

| 检查项 | 结论 |
| --- | --- |
| 仓库内漏洞披露政策（SECURITY.md / security.txt / .github/SECURITY.md） | 不存在（固定 commit 与本地 HEAD 全树均无） |
| Bug bounty / 披露邮箱 / 安全联系渠道 | 无（README、Makefile、slither.config.json 均无） |
| 是否存在已部署的线上实例 | 无部署地址、无区块浏览器链接；README 表述为 "We plan on launching"，主网与 ZKSync 部署均属计划态 |
| 项目性质声明 | README 未出现"审计练习 / 教学项目"字样；但仓库本身即 Cyfrin 审计练习库（`Cyfrin/7-boss-bridge-audit`），并含 `scope.txt`、`make slither`/`make aderyn`、`Audit Scope Details`/`Actors/Roles`/`Known Issues` 等审计作业模板段落 |
| 历史审计产物 | 固定 commit 树内存在 `audit-data/2023-09-01-boss-bridge-audit.md`（14,204 B）；本地 main 将其移入独立分支 `origin/audit-data`（7ec1e86） |

**授权结论**：本次审查的唯一合法对象是本地克隆的源码快照与本地测试环境（anvil / forge fork）。授权来源是"公开审计练习仓库 + 本地静态分析"，不涉及任何真实部署合约、真实用户资金或第三方基础设施；审查动作限定为读代码、写 PoC 测试、跑本地工具。

**独立性纪律**：`audit-data/2023-09-01-boss-bridge-audit.md` 为官方审计报告，属污染源。M0–M3 期间不读取该文件、不读取审计报告类第三方结论，以确保结论独立产出。

## 2. 范围收敛

### 2.1 承诺基线（必须锁定的代码状态）

- README `Audit Scope Details` 指定 commit：`07af21653ab3e8a8362bf5f63eb058047f562375`
- Solc：`0.8.20`（`foundry.toml` 亦锁定 `solc_version = "0.8.20"`）
- 依赖：`openzeppelin-contracts@932fddf`、`forge-std@f73c73d`（gitmodule 指针对应固定 commit）

### 2.2 必审文件（4 个，共约 4.8 KB）

| 文件 | 固定 commit 下的 blob | 角色 |
| --- | --- | --- |
| `src/L1BossBridge.sol` | `ae9e6dfd` (3,713 B) | 核心：入金、出金、签名校验、暂停、signer 管理 |
| `src/L1Vault.sol` | `e9239224` (463 B) | 金库：持币 + 对 bridge 的无限授权 |
| `src/L1Token.sol` | `b54a6cfc` (337 B) | 被桥接的 ERC20（及其副本） |
| `src/TokenFactory.sol` | `396bec39` (1,123 B) | 部署 token 副本的工厂 |

`scope.txt` 与 README 的 in-scope 列表完全一致，无歧义。

### 2.3 范围外（README 明示或结构决定）

- L2 侧桥接合约（未交付，"still under construction"）
- 非 `L1Token` 系 ERC20 及 weird-ERC20 行为（README 明示 out-of-scope）
- L2 侧的签名校验服务、事件监听器 / mint 服务（链下，仓库外）
- 零地址校验缺失、魔法数字未提取常量、单点中心化 —— README `Known Issues` 已自认

### 2.4 基线漂移（重要，必须先修正）

本地工作区并非固定 commit：

| 项 | 固定 commit `07af2165` | 本地 HEAD `d59479c`（origin/main） |
| --- | --- | --- |
| `L1BossBridge.sol` | 直接 `token.transferFrom(...)`；`sendToL1` 修饰符顺序 `whenNotPaused nonReentrant` | 引入 `SafeERC20` + `safeTransferFrom`；补全 natspec；修饰符顺序改为 `nonReentrant whenNotPaused` |
| `L1Vault.sol` | 无 natspec | 增加 `@title/@author/@notice` 注释 |
| `L1Token.sol` / `TokenFactory.sol` | — | 内容一致（仅 CRLF 差异） |
| `README.md` | `Commit Hash: TBD` | `Commit Hash: 07af2165...`，新增 Token Compatibility / Getting Started 等段落 |

即：上游工作副本（本地克隆）的 `src/L1BossBridge.sol` 已是**修复后**版本，直接对它做复现会漏掉一类"非标准 ERC20 返回值处理"问题。为后续里程碑建立无歧义基线，已将固定 commit 的 4 个 in-scope 文件落到本仓库 `src/`（固定 commit 快照，与上游 raw 内容逐字节对齐，仅 LF 行尾）。

审查基线规则：**所有结论只对本仓库的固定 commit 快照（`src/`，commit `07af21653ab3e8a8362bf5f63eb058047f562375`）生效**；上游工作副本仅用于对照漂移。

## 3. 威胁模型（攻击者 = 普通以太坊用户，无特权角色）

### 3.1 资产

1. `vault` 内锁定的 BBT（上限 `DEPOSIT_LIMIT = 100_000 ether`）
2. 由 `Deposit` 事件驱动的 L2 侧增发供应量（链下 mint）
3. 用户在 L1 的余额与其对 bridge/vault 的授权额度
4. 出金授权体系（signer 集合与签名密钥）
5. `L1Token` 供应量完整性（固定 1,000,000 BBT 初始供应 × 副本）

### 3.2 信任边界

```
EOA 用户 ──(permissionless)──> L1BossBridge.depositTokensToL2 ──> L1Vault(持币)
                                     │
                                     └── emit Deposit ──> [链下监听器] ──> L2 mint
EOA 用户 ──> L1BossBridge.withdrawTokensToL1/sendToL1 ──(ECDSA 签名)──> target.call
                     ▲
              Bridge Operator 私钥（链下，仓库外）
Owner ──> pause / unpause / setSigner
```

四个断点构成全部风险面：用户→bridge 的入金入口、事件→链下 mint 的事实传递、签名→出金执行的授权环节、owner→角色配置。

### 3.3 核心风险点（结构性，非实现细节）

1. **入金入口无调用者身份绑定**：`depositTokensToL2(from, l2Recipient, amount)` 的 `from` 由调用者任意指定，合约侧唯一的约束是 `from` 对 bridge 的 allowance/余额。普通用户可替他人"发起入金"，把第三方的授权额度变成自己的跨链铸币凭据；`l2Recipient` 与 `from` 解耦进一步割裂了资金来源与铸币归属。

2. **事件是跨链资金的唯一事实源，且链上无对账结构**：L1 侧不记录 deposit 的唯一标识/序号，也不记录"某笔 deposit 是否已出金"。跨链一致性完全外包给链下服务的解析与去重能力，链上无法表达"每笔入金最多对应一次出金"。

3. **出金授权过于通用且无消耗语义**：出金路径把"签名"当作唯一闸门，签名的消息体是通用的 `(target, value, data)` 三元组；签名既不绑定具体用户、金额上限、链 ID、有效期，也没有 nonce/已用标记。对普通用户而言，任何一笔可获得的有效签名都是可复用、可改造的资源；而 bridge 本体持有对 vault 的无限额度，`sendToL1` 又是任意 target 的 `call`，出金闸门一旦被绕过，代价直接等于 vault 全额。

4. **额度语义与会计语义错位**：`DEPOSIT_LIMIT` 校验的是 `vault` 当前余额 + 本次金额，而不是"累计入金"。任何使 vault 余额下降的操作都会重新释放额度空间；限额因而不能作为资金规模的风险上限，只能作为瞬时余额上限。

5. **权限集中（已知但需显式建模）**：owner 单点可 `setSigner`、`pause`；单个 operator 私钥即代表 L1→L2 出金的完整授权；vault 的 owner 是 bridge，bridge 对 vault 有 `type(uint256).max` 授权 —— 中心化风险被 README 承认为 known issue，但仍应作为威胁模型中的"特权滥用"分支显式保留。

6. **TokenFactory 的部署面**：`deployToken` 由 owner 传入任意 `contractBytecode` 并 `create`，产物即桥接资产本身。若 token 副本行为偏离 `L1Token`（含 approve/transfer 语义、返回值、回调），桥接的记账与额度假设全部失效 —— README 用"假定永远是 L1Token 副本"把该分支移到范围外，但这是威胁模型里的一个显式假设，而非不存在。

### 3.4 候选不变式（M1 后半待证清单）

| ID | 不变式 | 当前链上可表达性 |
| --- | --- | --- |
| I1 | vault 余额 ≥ 所有未出金入金的累计额 | 可表达，但合约无累计变量 |
| I2 | 每笔 deposit 至多导致一次 L2 mint | 链上不可表达（无 depositId / 无序号） |
| I3 | 出金仅在该签名绑定"特定用户 + 特定金额 + 一次性 nonce"时成立 | 当前签名结构不含 nonce/chainId/expiry |
| I4 | `DEPOSIT_LIMIT` 约束的是累计入金而非瞬时余额 | 当前实现按余额判定 |
| I5 | bridge 只能把 vault 资金按 `transferFrom(vault → 指定收款人, amount)` 移动 | `sendToL1` 为任意 `(target, value, data)` |
| I6 | 只有 vault 的 owner（bridge）可动用 vault 资金 | 成立，但授权额度为无限 |
| I7 | 入金的 `from` 必须是真实出资方（`msg.sender` 或经其显式授权的地址） | 当前无此绑定 |

### 3.5 M1 阶段的攻击者能力假设

- 可任意调用所有 `external/public` 函数，可构造任意 `from`/`l2Recipient`/`amount`
- 可观察到全部 `Deposit` 事件与交易 calldata（公开 mempool/链上数据）
- 可重放任何在链上出现过的签名载荷（普通用户即可获得自己那笔出金签名）
- 不可获得 owner / operator 私钥，不可修改链下服务
- 可部署辅助合约（用于回调、授权、代付），可用闪电贷式资金放大

## 4. 后续验证方向

1. 在固定 commit 快照（`src/`）上建立 foundry 工程（remapping 指向 `lib/`），跑通 `forge build` / `forge test`，确认既有测试（实际 18 个用例）的通过基线。
2. 逐条为 §3.4 不变式写"应当成立"的 fork 测试，先证伪再定级。
3. 出金签名建模：把 I3 的一次性/域绑定要求形式化为测试断言，作为后续 severity 判定的锚点。
