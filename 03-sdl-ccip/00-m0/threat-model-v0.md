# Threat Model v0 — 03-sdl-ccip（SDL CCIP Bridge）

> **本文件不构成结论。** 所有 `TM-xx` 均为**待证伪假设**，仅用于给 M1 提供可判定的命题与给 M2 提供测试靶点。
> 任何条目在 M1 得出「成立 / 不成立 / 需动态验证」之前，不得写进交付报告，也不得标注严重级别。
> 基线：commit `0fa34a2`（哈希见 [`scope.md`](scope.md) 第 6 节）。行号引用均指该基线。

---

## 0. 阅读约定

| 记号 | 含义 |
|---|---|
| `TM-xx` | 链上攻击面假设（M1 必须逐条给出三态结论） |
| `TM-Lxx` | 链下面假设（L 级，单独成章，不与资金面混排） |
| `I-xx` | 候选不变量（M2 的 `_holds` 靶点） |
| `V-xx` | 初看已被覆盖的面（M1 需用 POC 反证，防止"看起来安全"） |
| `Q-xx` | 开放问题（无法靠代码回答，需设计意图确认） |
| 优先级 `H/M/L/I` | **不是严重级别**，只是 M1 的排查顺序建议（H 先看 / I 仅记录） |

---

## 1. 资产清单

| # | 资产 | 持有位置 | 受损后果 |
|---|---|---|---|
| A1 | LP 本金（ERC-20，示例 LINK） | 金库合约余额 | 直接资金损失 |
| A2 | LP 份额（ERC-20，`lvLP`） | LP 钱包 / 队列托管在 `address(this)` | 份额被稀释或错误计价 |
| A3 | `freeLiquidityAssets` 可提额度 | 桶变量 | 挤兑失败 / 资金被锁 |
| A4 | `badDebtReserveAssets`（实为 `free` 内的专项占用） | 桶变量 | 亏损吸收能力被抽空 |
| A5 | `protocolFeeAccruedAssets`（同上） | 桶变量 | 协议应收被侵占或永久锁死 |
| A6 | CCIP 结算消息完整性（routeId/fillId/金额/成败） | 跨链消息 | 伪造结算 → A1/A3 被改写 |
| A7 | 角色权限（5 类） | AccessControl | 治理被夺取 = 全系统失守 |
| A8 | 链下 proof 哈希（SentinelRegistry） | Sepolia 合约 | 监控可信度，无资金控制权 |
| A9 | 运维密钥（部署/owner、CRE user、外部服务凭证） | 本地 env | 间接控制 A7 / A8 |

---

## 2. 信任边界

```
                    ┌────────────────────────── 链下（L 级，见第 7 章）──────────────────────────┐
                    │  CRE DON（vault-health / bridge-…-advisor / queue-monitor，只读 + 外部 HTTP） │
                    │  Flask 参数建议端点   ·   本地 scripts（读状态 / 写 proof，持 owner key）      │
                    └───────────────┬───────────────────────────────────┬──────────────────────────┘
                          只读 RPC  │                                   │ 仅写 SentinelRegistry
                                    ▼                                   ▼
 ┌──────────┐   deposit/withdraw   ┌──────────────────────────────┐   ┌────────────────────┐
 │   LP     │◄────────────────────►│      LaneVault4626           │   │ SentinelRegistry   │
 │ (无许可) │   requestRedeem      │  ERC4626 + 5 桶 + 双状态机    │   │ (onlyOwner, 独立仓)│
 └──────────┘                      │  队列托管份额 = address(this) │   └────────────────────┘
                                   └───┬───────────┬──────────┬───┘
                     reserve/release/  │           │ SETTLEMENT│  GOVERNANCE: setPolicy /
                     executeFill       │           │ _ROLE     │  setSettlementAdapter / fee /
                     （OPS_ROLE）       │           ▼           │  emergencyReleaseFill
                                       │   ┌──────────────────┐ │
                                       │   │LaneSettlement    │ │        ┌──────────────────┐
                                       │   │Adapter (CCIP     │ │◄───────│ GOVERNANCE_ROLE  │
                                       │   │Receiver)         │ │  鉴权  │ (多签? 见 Q-01)  │
                                       │   └────────┬─────────┘ │        └──────────────────┘
                                       ▼            │           │
                              ┌────────────────┐    │ ccipReceive
                              │LaneQueueManager│    ▼
                              │只追加 FIFO     │  ┌────────────────────────────┐
                              └────────────────┘  │ CCIP Router（immutable）   │
                                                  └─────────────┬──────────────┘
                                                                │ 来源链消息
                                                  ┌─────────────▼──────────────┐
                                                  │ 源链 sender 合约            │
                                                  │ (chainSelector, sender)    │
                                                  │ 白名单由 vault 治理维护     │
                                                  └────────────────────────────┘
```

**边界语义**

1. **B1 无许可外部** ↔ 金库：ERC-4626 标准入口 + `requestRedeem` + `expireReservation`。
2. **B2 可信运营者（OPS）** ↔ 金库：预留 / 释放 / 垫付执行 / 队列处理。OPS 不能直接动 LP 本金，只能改「桶归属」与触发队列出金。
3. **B3 CCIP 信任根**：Router 由构造注入且 `immutable`；真正的内容信任落在 `(sourceChainSelector, sender)` 白名单，即**「源链某个合约不被攻破」是系统级前提**。
4. **B4 治理**：`GOVERNANCE_ROLE` 可改费率/上限/白名单/适配器/紧急释放；`DEFAULT_ADMIN_ROLE` 走 2 步移交 + 可配置 timelock（部署脚本强制 ≥ 2 天）。
5. **B5 资产**：ERC-20 自身行为（手续费代币、rebase、blocklist）视为外部假设，见 Q-04。
6. **B6 链下**：CRE 只读；写链仅 proof 哈希；外部服务只给建议。**但密钥复用与建议执行链构成间接信任面**（第 7 章）。

---

## 3. 角色与权限矩阵

| 能力 | DEFAULT_ADMIN | GOVERNANCE | OPS | PAUSER | SETTLEMENT（= adapter） | 任何人 |
|---|:--:|:--:|:--:|:--:|:--:|:--:|
| 授予/撤销任意角色（含自身，受 delay 约束） | ✅ | | | | | |
| 移交 admin（2 步 + delay） | ✅ | | | | | |
| `setPolicy`（费率/上限/热备提示） | | ✅ | | | | |
| `setTransferAllowlistEnabled` / `setTransferAllowlisted` | | ✅ | | | | |
| `setSettlementAdapter`（同时换 SETTLEMENT 持有人） | | ✅ | | | | |
| `claimProtocolFees` | | ✅ | | | | |
| `emergencyReleaseFill`（≥ delay） | | ✅ | | | | |
| `setEmergencyReleaseDelay`（1–30 天） | | ✅ | | | | |
| `reserveLiquidity` / `releaseReservation` / `executeFill` | | | ✅ | | | |
| `processRedeemQueue` | | | ✅ | | | |
| `setPauseFlags`（三开关） | | | | ✅ | | |
| `reconcileSettlementSuccess` / `reconcileSettlementLoss` | | | | | ✅ | |
| `deposit` / `mint` / `withdraw` / `redeem` | | | | | | ✅ |
| `requestRedeem`（他人份额需 allowance） | | | | | | ✅ |
| `expireReservation`（仅过期预留） | | | | | | ✅ |
| `adapter.setAllowedSource`（经 vault GOVERNANCE 鉴权） | | ✅ | | | | |

**部署期事实**（`script/Deploy.s.sol`）：`INITIAL_ADMIN` 同时获得 DEFAULT_ADMIN + GOVERNANCE + OPS + PAUSER 四权；`DEFAULT_ADMIN_DELAY ≥ 2 days` 为脚本硬性 `require`；适配器在暂停状态下注册（该函数不查暂停位）。

> 观察：**四权同址**是部署默认值，是否在生产改为角色分离，属 Q-01。

---

## 4. 候选不变量（M2 `_holds` 靶点）

| ID | 命题 | 当前可读证据 | 备注 |
|---|---|---|---|
| I-01 | `totalAssets() == free + reserved + inFlight − min(protocolFee, free+reserved+inFlight)` | `LaneVault4626.sol:164-170` | 仅定义式恒真，但 `>=` 分支会截断为 0 |
| I-02 | `asset.balanceOf(vault) ≥ free + reserved + inFlight` | `:491-494` 仅在 success 路径瞬时校验 | 全局不变量未在每步维持 |
| I-03 | `Σ balanceOf(所有地址) == totalSupply`，且 `balanceOf(vault) == Σ 队列中 shares` | `:347`（托管）`:371`（burn） | 队列删除与 burn 的顺序需对齐 |
| I-04 | 队列无空洞：`head..tail` 连续、`pendingCount == tail−head+1`、FIFO 出队顺序 | `LaneQueueManager.sol:41-86` | 重置分支 `:71-76` 需 fuzz |
| I-05 | Route/Fill 状态机只沿允许边转移，终态不可再变 | `:42-56`、各函数状态断言 | 枚举 + 非法转移全排列 |
| I-06 | 只有 SETTLEMENT 改结算、只有 GOVERNANCE 改策略/白名单/费率 | `:474`、`:514`、`:233+` | 权限最小化 |
| I-07 | `globalPaused` 时任何改变 LP 资产/份额的入口都拒绝 | 见第 6 章矩阵（存在两处例外） | 例外是否设计意图 = Q-02 |
| I-08 | `reserved + inFlight ≤ maxUtilizationBps × totalAssets / 1e4` | `:391-395` 仅 reserve 处校验 | fill 不改变两者之和，故可能全局成立 |
| I-09 | `protocolFeeBps ≤ protocolFeeCapBps ≤ 1e4` 且 `badDebtCut + protocolFee < 1e4` | `:240-252` | 组合钳制逻辑有「超限静默归零」分支 |
| I-10 | 无 delegatecall / selfdestruct / proxy，存储不可被外部改写 | 全文件无相关 opcode | 与"非可升级"承诺一致 |
| I-11 | 份额价格在 `claimProtocolFees` 前后不变 | 由 I-01 推导（见专题 A） | 需数值验证 |

---

## 5. 状态机与非法转移

**Route**：`None → Reserved → Filled → SettledSuccess | SettledLoss`；`Reserved → Released`（OPS 主动或任何人过期）。
**Fill**：`None → Executed → SettledSuccess | SettledLoss`。

| # | 非法转移 / 重复动作 | 现有拦截 | 待验证点 |
|---|---|---|---|
| S1 | `Reserved → Filled` 但金额不等 | `:455` `route.amount != amount` | 部分垫付场景是否被完全排除 |
| S2 | 同一 `fillId` 二次执行 | `:458` `fill.status != None` | fillId 由 OPS 生成，碰撞/复用面 |
| S3 | `Filled → SettledLoss` 由 emergency 与 reconcile 双路径 | 两处都改 `route.status = SettledLoss`；`fill.status` 检查 `Executed` | **双路径竞态**：emergency 后 reconcile 必须 revert（靠 fill 状态） |
| S4 | `Released` 后再 `executeFill` | `:454` 要求 `Reserved` | 抢跑顺序（TM-06） |
| S5 | `Settled*` 后再任何转移 | 各入口要求前置状态 | 全排列校验 |
| S6 | `route.fillId` 与 `fill.routeId` 双向不一致 | `:485-486` / `:526-527` 双查 | 交叉表完整性 |

---

## 6. 链上攻击面假设（TM-01 … TM-20）

### 6.1 逐条假设

| ID | 入口 | 假设（待证伪） | 潜在影响 | 验证方式 | 优先级 | 关联 |
|---|---|---|---|---|---|---|
| **TM-01** | `deposit`/`mint` + 直接 ERC-20 转入 | 由于 `totalAssets()` 取桶变量而非 `balanceOf`，捐赠不进入定价；配合 `_decimalsOffset()=3`，经典首存通胀不可行。但"桶与余额脱钩"是否产生别的套利路径未证 | 份额定价偏差 | `_poc_`：捐赠者损益 + 首存者份额；`_holds_` I-01/I-02 | M | I-01 I-02 |
| **TM-02** | `withdraw`/`redeem`/`maxWithdraw` | `previewRedeem`（向下取整）与 `super.withdraw`（份额向上取整）两套口径只在 1 wei 级不一致，不产生价值转移；但 `maxWithdraw` 可能高估可执行额 | 交易 revert / UX 层误导 | 边界 fuzz（1 wei、极小 totalSupply） | L | I-01 |
| **TM-03** | `claimProtocolFees` + 全流程 | **协议费双扣**：`protocolFeeAccrued` 既从 `totalAssets()` 扣除（`:166-169`），又占用 `availableFreeLiquidityForLP()` 的可提额度（`:200-206`）。假设该双口径在数学上自洽（领取不改变 NAV、不产生套利），但会放大"份额价格 vs 可提现金额"背离 | LP 误判可提额 / 挤兑顺序价值 | 数值实验 + `_holds_` I-11（领取前后 `convertToAssets(1e18)` 不变） | **M** | 专题 A |
| **TM-04** | `reconcileSettlementSuccess` | 余额校验为「聚合桶值 + 本次净费 ≤ `balanceOf`」，故**早有盈余（捐赠、未领取费、其他路径遗留）可被当作本次费用入账**；单一允许源被攻破时，可把自由盈余洗成 `badDebtReserve`/`protocolFee` 并最终被 `claim` | LP 可提额度被侵蚀 | 构造 `balanceOf > currentHeld` 后声明大额 fee；`_poc_` | **M** | 专题 B、TM-13 |
| **TM-05** | `processRedeemQueue` | **队列头阻塞**：逐条 `previewRedeem` 判额度，头部不满足即 `break`（`:362-367`），而队列**不可取消**；一个大额或"刚好卡住"的头请求可长期阻塞后续全部退出 | 退出 DoS / 挤兑排队失效 | 构造头阻塞 + 后续小额请求；`_poc_` 断言后续请求长期 pending | **H** | 专题 C、I-04 |
| **TM-06** | `expireReservation` | 该函数**不查 `globalPaused` / `reservePaused` 且无角色**（`:429-446`），任何人可在紧急暂停期解除过期预留；且可抢跑 `executeFill`（后者要求 `Reserved`）使其 revert | 运营动作被竞态打断；暂停语义被绕过（无直接资金损失） | 抢跑 POC + 断言 `executeFill` revert；另测 `expiry` 设为过去/0 的即时自解除 | M | I-07、S4 |
| **TM-07** | `executeFill` | `route.expiry` 未在 `executeFill` 校验（`:448-472`），过期预留仍可垫付（只要未被 expire）；与 TM-06 构成时间窗竞态 | 顺序依赖，无直接损失 | 过期后 executeFill，断言成功 | L | S4 |
| **TM-08** | `reserveLiquidity` | 利用率分母用 `totalAssets()`（已扣协议费），分子含 `reserved + inFlight`；协议费累积会**收紧**上限（保守）。但 `maxUtilizationBps = 0` 时任何预留恒 revert（不可用而非不安全） | 可用性；参数治理边界 | 参数矩阵 fuzz | I | I-08 |
| **TM-09** | `_update` / `_isTransferExempt` | 白名单对 `from/to ∈ {0, this, queueManager}` 全放行（`:611-616`）；外部无法伪造 `from = address(this)`，故无绕过 | 无（若成立） | 尝试构造 `transferFrom` 绕过；`_poc_` 期望 revert | I | V-02 |
| **TM-10** | `requestRedeem`（`owner ≠ msg.sender`） | 仅需 allowance 即可把**他人份额强制入队**，且不可取消（`:334-351`）；若 LP 曾对聚合器/路由无限授权，可被反复强制排队 → 退出被推迟到队尾 | 退出延迟（griefing） | 授权后第三方入队 POC；衡量队列深度放大 | M | I-04 |
| **TM-11** | 托管份额 | 入队份额转至 `address(this)` 后仍计入 `totalSupply`，`previewRedeem` 分母正确；`dequeue` 先取再 `_burn(this)`，顺序不产生双花 | 无（若成立） | `_holds_` I-03：`balanceOf(vault) == Σ 队列 shares` | L | I-03 |
| **TM-12** | `emergencyReleaseFill` / `reconcileSettlementLoss` | **幽灵资产**：两处都直接 `freeLiquidityAssets += recoveredAssets`（`:534`、`:584`）而**不做余额校验**，与 `reconcileSettlementSuccess` 的 `BalanceDeficit` 校验（`:491-494`）**不对称**。若对端上报 recovered 但代币未实际到账（或治理传入虚假值），`free` 虚增 → 后续 `withdraw`/`processRedeemQueue` 要么 revert，要么让先提取者拿走他人本金 | **直接资金损失 / 挤兑失序** | `_poc_`：`recovered > 0` 且不转账 → 断言 `free` 虚增、后续转账失败或被他人提走；`_holds_` I-02 | **H** | 专题 B、I-02 |
| **TM-13** | 允许源被攻破 | 若 `(selector, sender)` 白名单中的源合约被攻破，攻击者可对**已知 fillId**（事件公开）声明任意 `netFeeIncome`（上限受 `balanceOf` 约束），把 `free` 洗成 `badDebt`/`protocolFee`；`principalAssets` 必须等于 `fill.amount` 才能通过 | 信任假设失效下的最大损失面 | 量化 `balanceOf − currentHeld` 上界；`_poc_` 在 mock 源下复现 | M | TM-04、B3 |
| **TM-14** | 跨链重放 | replay key = `keccak(selector, sender, messageId)`，且在外部调用**前**落盘（`:79-88`，CEI 正确）；payload 绑 `version/targetVault/chainId`；不同链 selector 不同 → 跨链重放不成立 | 无（若成立） | `_poc_` 重放同一 messageId 期望 `ReplayDetected` | I | V-01 |
| **TM-15** | `abi.decode(message.sender,(address))` | 假设 CCIP 传入 32 字节左填充地址；非 EVM 源链（如 Solana）编码不同会 revert，表现为可用性而非资金风险 | 消息处理失败 | 构造非标准 sender 编码 | L | — |
| **TM-16** | `setAllowedSource` 鉴权桥 | 适配器用 `vault.GOVERNANCE_ROLE()` + `hasRole` 反查（`:100-103`）；治理一旦换手，白名单控制权随之转移。风险不在函数而在**治理集中度**（部署默认四权同址、可为 EOA） | 治理单点 | 读部署记录 + Q-01 | M | A7、Q-01 |
| **TM-17** | `claimProtocolFees` | 双上限（`≤ protocolFeeAccrued` 且 `≤ freeLiquidity`，`:548`）；结算亏损后 `free` 下降可能使已有 fee 永久不可领（锁死而非被盗） | 资金锁死 | 亏损后 claim 断言 revert | L | I-01 |
| **TM-18** | `processRedeemQueue(maxRequests)` | 无上限参数，传大值导致 gas 爆炸 revert；仅可用性 | 运营失败 | gas 边界测试 | I | — |
| **TM-19** | `LaneVaultScaffold` | 该合约不部署但被测试引用；若与 vault 逻辑漂移，链下 Python 模型与仿真结论失真 | 结论可信度 | 逐函数对照（M1） | L | — |
| **TM-20** | 部署脚本 | 部署即三暂停 + 适配器注册（该函数不查暂停位）；`INITIAL_ADMIN` 四权同址；广播使用单一私钥环境变量 | 部署期密钥面 | 审查脚本 + Q-01 | L | A9 |

### 6.2 暂停覆盖矩阵（现状，供 I-07 判定）

| 入口 | 角色 | `globalPaused` | `depositPaused` | `reservePaused` | 触及资金 |
|---|---|:--:|:--:|:--:|:--:|
| `deposit` / `mint` | 公开 | 拦 | 拦 | — | 入金 |
| `withdraw` / `redeem` | 公开 | 拦 | — | — | 出金 |
| `requestRedeem` | 公开 | 拦 | — | — | 份额托管 |
| `processRedeemQueue` | OPS | 拦 | — | — | 出金 |
| `reserveLiquidity` / `releaseReservation` / `executeFill` | OPS | 拦 | — | 拦 | 记账 |
| `reconcileSuccess` / `reconcileLoss` | SETTLEMENT | 拦 | — | — | 记账 + 余额校验 |
| `claimProtocolFees` | GOVERNANCE | 拦 | — | — | 出金 |
| **`expireReservation`** | **公开** | **不拦** | **不拦** | **不拦** | 记账 |
| **`emergencyReleaseFill`** | GOVERNANCE | **不拦** | — | — | 记账（无余额校验） |

**两点待判**：`expireReservation` 完全脱离暂停语义是否符合设计（Q-02）；`emergencyReleaseFill` 不查 `globalPaused` 是否为"逃生舱"刻意设计（Q-03）。

### 6.3 专题 A — 协议费双口径

`totalAssets()` 减 `protocolFeeAccrued`（NAV 口径），`availableFreeLiquidityForLP()` 又减 `protocolFeeAccrued + badDebtReserve`（可提口径），而两个专项都**物理存放在 `freeLiquidityAssets` 里**。

待证命题：
1. `claimProtocolFees(x)` 后 `convertToAssets(1e18)` 不变（因为 `free −= x` 与 `protocolFee −= x` 对 `totalAssets` 的净影响为 0）。
2. 费累积期间新增 LP 的入场价格是否被 `badDebtReserve` 的"隐形占用"扭曲。
3. `_assertAccountingInvariants()` 只校验 `专项 ≤ free`（`:622-629`），**不校验 `free + reserved + inFlight` 与 `balanceOf` 的关系** → TM-12 的温床。

### 6.4 专题 B — 余额校验的不对称

| 路径 | 是否校验实际余额 | 代码 | 推论 |
|---|---|---|---|
| success | ✅ `currentHeld + fee ≤ balanceOf` | `:491-494` | 防凭空计费，但容忍历史盈余（TM-04） |
| loss（reconcile） | ❌ 直接 `free += recovered` | `:534` | 幽灵资产（TM-12） |
| emergency release | ❌ 同上 | `:584` | 治理可直接制造幽灵资产（TM-12） |
| claim | ❌ 只查桶值上限 | `:548` | 依赖 I-02 全局成立才安全 |

### 6.5 专题 C — 队列头阻塞与不可取消策略

`processRedeemQueue` 在头部额度不足时 `break`（整批停止），队列 policy 为 `no_cancel_once_enqueued`。组合后果待证：

1. 单个大额请求可使后续全部请求长期挂起（TM-05）。
2. 结合 TM-10（第三方强制入队），攻击者可**定向**把某 LP 的退出推到队尾。
3. 队列深度本身是链下 `queue-monitor` 的监控指标（L 级），链上无时限兜底 → 是否构成"必须依赖链下干预"的设计缺陷 = Q-05。

---

## 7. 链下面（L 级，单列，不与资金面混排）

| ID | 面 | 假设 | 影响 | M1 动作 |
|---|---|---|---|---|
| **TM-L01** | CRE 三工作流（`workflows/*/my-workflow/main.ts`） | 只读链上状态 + （bridge-…-advisor）HTTP 调外部服务；`consensusIdenticalAggregation` 保证多节点一致；无链上写权 | 监控失真，无资金控制 | 读源码确认无写调用、无密钥 |
| **TM-L02** | `platform/bridge_analyze_endpoint.py` | Flask 端点接收链上快照并调外部服务；**鉴权/限流/prompt 注入面未验证** | 服务滥用、成本消耗、建议被操纵 | 读源码；构造恶意快照字段测试是否影响输出结构 |
| **TM-L03** | 外部建议 → 治理执行链 | 建议仅文本输出，但存在"外部推荐 → OPS/治理直接 `setPolicy`"的人为捷径 | 参数被间接操纵 | 检查 scripts 是否自动提交参数变更 |
| **TM-L04** | `scripts/record-bridge-proofs.mjs` | 用本地 owner key 写 Sepolia `SentinelRegistry`（`onlyOwner`）；key 与部署/治理 key 是否同源未证 | proof 被伪造/覆盖；若同源则放大 A7 风险 | 读脚本确认 key 来源与最小权限；核对 `0x703C…` 是否复用 |
| **TM-L05** | 依赖与供应链 | workflow 各自独立 `node_modules`，`bun.lock` 被 `.gitignore` 排除 → 构建不可复现 | 依赖投毒不可检测 | 检查是否提交 lock、pin 版本 |
| **TM-L06** | `scripts/*.sh`、`read-vault-state.sh` | 通过 `cast` 读链，参数来自 env/CLI；无写操作 | 低 | 快速通读 |

> 链下面一律 `L` 级：**没有任何链上写权限**，因此不影响 A1–A7；但 TM-L04 的密钥复用若成立，会间接抬升 A7/A8 风险。

---

## 8. 初看已被覆盖的面（V，需反证）

| ID | 面 | 现状证据 | M1 反证动作 |
|---|---|---|---|
| **V-01** | 跨链重放 | replay key + CEI 顺序 + 域绑定 + fill 状态机四重 | 重放同 messageId、换 selector、改 `targetVault`、改 `chainId` 各跑一次 POC，期望全 revert |
| **V-02** | 转账白名单绕过 | `_isTransferExempt` 仅对 `0`/`this`/`queueManager` 放行 | 尝试 `transferFrom` 伪造 from、用合约自转、用队列地址做 to |
| **V-03** | 重入 | 20 个状态变更入口中 14 个带 `nonReentrant`；6 个 `set*` 无修饰符但无外部调用 | ERC-777/回调型 ERC-20 mock 下重入测试；确认 `set*` 无外部调用路径 |
| **V-04** | 首存通胀 | `_decimalsOffset() = 3` + 桶变量定价 | 经典攻击 POC，断言攻击者亏损 |
| **V-05** | 管理权 2 步移交 | `AccessControlDefaultAdminRules` + 脚本 `require(delay ≥ 2 days)` | 尝试单步夺取 admin / 绕过 delay |

---

## 9. 开放问题（需设计意图，不靠代码回答）

| ID | 问题 | 影响 |
|---|---|---|
| **Q-01** | 生产环境四权（ADMIN/GOV/OPS/PAUSER）是否分离？多签还是 EOA？`0x703C…` 是否同时是部署者、治理、SentinelRegistry owner？ | 决定 TM-13 / TM-16 / TM-L04 的实际风险上限 |
| **Q-02** | `expireReservation` 脱离暂停语义是刻意（防预留永久锁死）还是遗漏？ | I-07 的例外是否要写进不变量 |
| **Q-03** | `emergencyReleaseFill` 不查 `globalPaused` 是否为"暂停期仍需逃生"的刻意设计？ | 同上 |
| **Q-04** | 底层资产是否可能为手续费代币 / rebase / 带 blocklist 的 ERC-20？ | 若可能，I-02 与全部余额校验失效 |
| **Q-05** | 队列无超时兜底、依赖链下 `queue-monitor` 告警，是否接受"必须人工干预"的运维前提？ | TM-05 的严重性判定 |
| **Q-06** | `targetHotReserveBps` 注释明确"advisory, 不链上强制"，是否接受该参数无约束力？ | 防误读为安全参数 |

---

## 10. 与 M1 / M2 的交接

| 阶段 | 动作 | 产出 |
|---|---|---|
| M1 | 对 TM-01…TM-20 逐条给出「成立 / 不成立 / 需动态验证」；补读链下面给 TM-L01…L06 定性；把 I-01…I-11 细化为可执行断言 | 假设三态表 + 断言草案 |
| M2 | `_holds_`：I-01…I-11 逐条写性质断言（现状预期 **RED**）；`_poc_`：成立的 TM 逐条写最小复现（现状预期 **GREEN**） | 双轨测试 + 首次全量运行报告 |
| M3 | 修复落 `src_fixed/`，双轨翻转验证（POC→RED、HOLD→GREEN），`src/` 哈希不变 | 修复对照 + 回归报告 |

**M1 优先顺序建议**：TM-12 → TM-05 → TM-04/TM-13 → TM-03 → TM-06/TM-10 → 其余。

---

## 11. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-12-04 | v0 | 初版：6 条信任边界、5 类角色、2 套状态机、20 条链上假设 + 6 条链下假设 + 11 条候选不变量 + 6 条开放问题；全部标注为待证伪 |

## 12. 相关文档

- [`M0-task-card.md`](M0-task-card.md) — 阶段目标、红线、交付验收
- [`scope.md`](scope.md) — 基线 commit、哈希表、禁读清单、双轨命名
