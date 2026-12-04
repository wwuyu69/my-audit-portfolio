# M1 Findings (Merged) — 03-sdl-ccip

> 基线：commit `0fa34a2`（哈希见 [`../00-m0/scope.md`](../00-m0/scope.md) 第 6 节）
> 合并日期：2026-12-04 · 阶段：M1 收口 / M2 第一步
> 证据来源：`test/_poc_/`（17 例 GREEN）+ `test/_holds_/`（9 例 RED、7 例 GREEN 对照）
> **`src/` 全程零修改**（4 个文件 SHA-256 与基线逐字节一致）

---

## 0. 阅读须知

1. **本文只写已验证项。** 每条结论都能定位到 `src/文件:行号` 与一个可重复运行的测试。
2. **CVSS 分数与审计评级并列给出。** 两者在本项目会系统性背离（见 §6），背离原因比分数本身重要。
3. **前置条件单独成列。** 本系统的权力高度集中在 `SETTLEMENT_ROLE`，不写清前置条件会把"设计内权力"误报成"外部漏洞"。
4. 已证伪的假设单独列在 §5，**不得**再被引用为风险。

---

## 1. 缺陷总览

| ID | 标题 | 合并自 | CVSS 3.1 | 审计评级 | 前置条件 |
|---|---|---|---|---|---|
| **F-01** | 结算入账以"库存差额"为基准，历史盈余可支付伪造费用 | TM-12、TM-04、TM-13 | `AV:N/AC:H/PR:H/UI:N/S:U/C:N/I:H/A:H` = **5.9** | **High** | `SETTLEMENT_ROLE`（适配器 / 允许源消息签发权） |
| **F-02** | F-01 的可利用形态：NAV 三明治套利（含协议费变现） | TM-04 + TM-13 闭环 | 同 F-01（**不重复计分**） | **High** | 同上 + 攻击者自有资金 |
| **F-03** | 退出通道系统性失效：头阻塞 + 坏账楔子 + 无时间兜底 | TM-05、TM-03'、TM-05c | `AV:N/AC:L/PR:N/UI:N/S:U/C:N/I:L/A:H` = **8.1** | **High** | 楔子部分：**无前置条件**（正常运行即产生） |
| **F-04** | 暂停档位语义不闭合，且权限顺序倒置 | TM-06 | `AV:N/AC:H/PR:N/UI:N/S:U/C:N/I:H/A:L` = **6.4** | **Medium** | 需当局处于暂停态且存在已过期的预留 |
| **F-05** | 代客赎回语义过宽：强制入队 + 收款人重定向 | TM-10 | `AV:N/AC:L/PR:L/UI:N/S:U/C:N/I:H/A:L` = **7.1** | **Medium**（见 §6 说明） | 份额 `allowance`（聚合器 / 被攻破的 spender / 残留无限授权） |
| **F-06** | 全额赎回因舍入必然 revert（ERC-4626 一致性） | TM-02 实例 | `AV:N/AC:H/PR:N/UI:N/S:U/C:N/I:N/A:L` = **3.1** | **Low** | 无 |

**去重说明**：F-02 与 F-01 是**同一根因的利用形态**，不单独计分，只在攻击链中展开；F-03 由三个独立代码缺陷合并（三者共享"退出通道"这一攻击面，单独评级会重复计算可用性影响）。

---

## 2. 攻击链 A：资金窃取链（F-01 → F-02）

### 2.1 链路图

```
┌─────────────────────────────────────────────────────────────────────┐
│ ① 制造盈余（F-01 前半）                                             │
│    reserve → executeFill → reconcileSettlementLoss(fill, p, 0)      │
│    代币一枚不出库，会计下调 p     ⇒  surplus = balance − Σbuckets = p │
│    src:514-543（loss 路径无任何余额校验；success 路径有，src:491-494）│
└────────────────────────────┬────────────────────────────────────────┘
                             │  surplus 是"无主之财"
                             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ ② 压低 NAV                                                          │
│    totalAssets() = free + reserved + inFlight − protocolFee          │
│    ⇒ NAV 下降 p，份额价格下跌                                        │
└────────────────────────────┬────────────────────────────────────────┘
                             │
              ┌──────────────┴───────────────┐
              ▼                              ▼
┌──────────────────────────┐   ┌──────────────────────────────────────┐
│ ③a 攻击者低估入场        │   │ ③b 直接洗白（不需要入场）             │
│   deposit 于低价位       │   │   reconcileSettlementSuccess(        │
│   （实测 40k → 50% 份额）│   │     fill, principal, fee = surplus)  │
└────────────┬─────────────┘   │   BalanceDeficit 只校验"库存总量"，   │
             │                 │   surplus 恰好补上差额 ⇒ 通过，零流入 │
             │                 └───────────────┬──────────────────────┘
             │                                 │
             │                                 ▼
             │                 ┌──────────────────────────────────────┐
             │                 │ fee 被拆成三个出口：                   │
             │                 │  · free += fee     → 全体 LP 分摊     │
             │                 │  · badDebt += 10%  → 永久楔子（F-03）  │
             │                 │  · protocolFee     → 治理可提取（真钱）│
             │                 └──────────────────────────────────────┘
             ▼
┌─────────────────────────────────────────────────────────────────────┐
│ ④ 记回 NAV 后按高价退出                                              │
│    实测：投入 40k，赎回 70k，净赚 30k；受害者 NAV 100k → 70k          │
│    金库余额恰好只剩受害者的可赎回额（代币守恒，非凭空增发）            │
└─────────────────────────────────────────────────────────────────────┘
```

### 2.2 关键判据（为什么总量守恒还叫"窃取"）

利润不是铸出来的，是**按份额比例从其他 LP 的 NAV 里切走的**。所以任何"balanceOf 对得上总账"的检查都发现不了它——这也解释了为什么这道 `BalanceDeficit` 校验给了虚假的安全感。

### 2.3 实测数据

| 步骤 | 数值 | 断言位置 |
|---|---|---|
| 写损后盈余 | 60,000e18 | `POC-TM-04-13::test_POC_TM04_surplusPaysFabricatedFee` |
| 伪造费用入账（零流入） | Δaccounted = +60,000e18，Δbalance = 0 | 同上 |
| 坏账储备沉淀 | 6,000e18（10%） | 同上 |
| 三明治净利 | +29,999.999e18 / 本金 40,000e18 | `::test_POC_TM04_TM12_closedLoop_navSandwich` |
| 受害者 NAV | 100,000e18 → 70,000e18 | 同上 |
| 协议费变现 | 3,000e18 真实出库（bps=5%） | `::test_POC_TM04_surplusBecomesClaimableProtocolFee` |

### 2.4 F-01 的三个独立代码缺陷（合并成分）

| # | 缺陷 | 位置 | 性质 |
|---|---|---|---|
| a | `reconcileSettlementLoss` / `emergencyReleaseFill` 直接 `free += recovered`，无余额校验 | `src:534`、`src:584` | 与 success 路径（`src:491-494`）不对称 |
| b | `BalanceDeficit` 以 `currentHeld`（stock）为基准，而非本次流入（flow） | `src:491-494` | **校验参照系错误** |
| c | `netFeeIncomeAssets` 与 `principalAssets` 之间无任何比例约束 | 同上 | 实测可报"费用 = 本金 2.5 倍"（24k 本金 / 60k 费用） |

---

## 3. 攻击链 B：连环死锁链（F-05 → F-03）

### 3.1 链路图

```
┌──────────────────────────────────────────────────────────────────────┐
│ ① 诱导授权（F-05）                                                   │
│    LP 曾对聚合器/路由授予份额 allowance（无限授权是常态）              │
│    requestRedeem(shares, receiver, owner) 只需 allowance，不需要同意   │
└───────────────────────────┬──────────────────────────────────────────┘
                            │ SPENDER 代客入队
                            ▼
┌──────────────────────────────────────────────────────────────────────┐
│ ② 即时退出权被无声剥夺                                               │
│    入队前：maxWithdraw = 100k，availableFreeLiquidity = 100k          │
│    入队后：maxWithdraw = 0，   availableFreeLiquidity = 100k   ← 错位  │
│    份额转入 address(this) 托管，队列不可取消，redeem 直接 revert      │
└───────────────────────────┬──────────────────────────────────────────┘
                            │ 受害者现在只能"排队"
                            ▼
┌──────────────────────────────────────────────────────────────────────┐
│ ③ 队首阻塞（F-03 前半，src:362-367）                                 │
│    assetsDue(head) > available ⇒ break（整批停摆，非逐笔跳过）        │
│    实测：head 150k > available 80k ⇒ 尾部 50k 请求永远轮不到          │
│    跨 25 天 × 5 轮、maxRequests=1000 ⇒ processed 恒为 0               │
└───────────────────────────┬──────────────────────────────────────────┘
                            │
                            ▼
┌──────────────────────────────────────────────────────────────────────┐
│ ④ 坏账楔子（F-03 后半，无需攻击者）                                  │
│    W = NAV − available = badDebtReserve（reserved = inFlight = 0 时）│
│    实测：NAV 150k / available 145k / W = 5k = badDebtReserve          │
│    badDebt 只进不出（唯一释放口是亏损结算，而那时 NAV 已受损）         │
└───────────────────────────┬──────────────────────────────────────────┘
                            │
                            ▼
┌──────────────────────────────────────────────────────────────────────┐
│ ⑤ 死锁成型                                                           │
│    previewRedeem(剩余份额) ≥ W 恒大于 available ⇒ 队首永远付不起       │
│    无超时、无取消、无跳队；expiry 无上界时连无许可恢复通道也被关闭      │
│    ⇒ 受害者进入"有账面权益、无兑现可能"的终态                          │
└──────────────────────────────────────────────────────────────────────┘
```

### 3.2 F-03 的三个合并成分与各自的前置条件

| 成分 | 位置 | 前置条件 | 单独影响 |
|---|---|---|---|
| a. 头阻塞（`break`） | `src:362-367` | 队首应付款 > available（因利用率上限 60%，门槛 ≈ 40% NAV，**阻塞者自身也被托管**） | 批次停摆、流动性闲置 |
| b. 坏账楔子 | `src:164-170` + `src:200-206` | **无**（正常结算费用的 10% 即产生） | 先走者按含楔子的 NAV 全额退出；最后一人独立承担整块 |
| c. 无时间兜底 / expiry 无上界 | `LaneQueueManager.sol:51`（`enqueuedAt` 只写不读）；`src:382-405`（`expiry` 无校验） | 无 | 状态可无限期持续；`uint64.max` 可永久关闭唯一无许可恢复通道 |

### 3.3 实测数据

| 现象 | 数值 | 断言位置 |
|---|---|---|
| 流动性闲置（头阻塞） | available 80,000e18，尾部应付 50,000e18，processed = 0 | `POC-TM-05::test_POC_TM05_headBlocksAffordableTailRequest` |
| 时间不治愈 | 25 天 × 5 轮，processed 恒 0 | `::test_POC_TM05_blockSurvivesRepeatedProcessing` |
| expiry 无上界 | `type(uint64).max` → 10 年后仍 0，`expireReservation` revert | `::test_POC_TM05_maxExpiryReservationForeclosesPermissionlessRecovery` |
| 楔子恒等 | NAV 150,000e18，available 145,000e18，W = 5,000e18 = badDebt | `POC-TM-03::test_POC_TM03_wedgeEqualsBadDebtReserveAndIsUnreachable` |
| 分配不公 | LP1 得 74,999.999e18（全额）；LP2 账面 75,000e18 / 可提 70,000e18 | `::test_POC_TM03_firstExitFullNavLastExitAbsorbsWedge` |
| 永久卡死 | 3 × 30 天，processed 恒 0 | `::test_POC_TM03_wedgePermanentlyBlocksLastRedemption` |

### 3.4 与"纯粹的大户自伤式 DOS"的区别（重要修正）

M1 早期我把 F-03a 描述为"攻击者可低成本 DoS"，实测后必须纠正：

- **单靠头阻塞**：阻塞者必须自持 ≈40% NAV 且同被托管，属自伤式，收益只能是非资金的 ⇒ 定级 Medium。
- **叠加楔子**：不需要任何攻击者，只要出现"先走者把可提额度榨到接近 W"的挤兑，队首就**永久**卡死 ⇒ 定级 High。
- **叠加 F-05**：第三方可主动把受害者推进这个结构 ⇒ 从"被动风险"变成"可定向施加"。

---

## 4. 其余独立项

### 4.1 F-04 暂停档位语义不闭合（Medium）

**三个代码事实**

| # | 事实 | 位置 |
|---|---|---|
| a | `expireReservation` 无角色、不查 `globalPaused` / `reservePaused` | `src:429-446` |
| b | `emergencyReleaseFill` 不查 `globalPaused` | `src:562-593` |
| c | `reservePaused` 同时拦截 `releaseReservation` 与 `executeFill` | `src:409`、`src:450` |

**后果（实测）**

- 全局暂停期间：OPS 的 `releaseReservation` / `executeFill` 均 revert，而**任何地址**的 `expireReservation` 成功 → 路由进入终态 `Released`，解除暂停后 `executeFill` 仍 revert（不可逆）。
- 仅 `reservePaused` 时：运营者连自己预留的撤销权都没有，只能等人用过期通道代劳。
- 暂停期间治理仍可 `emergencyReleaseFill` 下调 NAV（实测 100k → 40k），而 LP 连 `withdraw` 都被拦。

**定性**：这不是"竞态"，是**权限顺序倒置**——角色持有者的可审计动作被禁，无许可且不可逆的动作被放行。

### 4.2 F-05 代客赎回语义过宽（Medium）

**事实**：`requestRedeem(shares, receiver, owner)` 在 `owner != msg.sender` 时只做 `_spendAllowance`，随后 `_transfer` 托管 + `enqueue(owner, receiver, shares)`（`src:334-351`）。

**后果（实测）**

- 入队前后：`maxWithdraw` 100k → 0，而 `availableFreeLiquidity` 仍为 100k（"有流动性但你取不出"）。
- `receiver` 可被发起者指定为自己 → 实测 100k 全额落入 spender，LP 得 0。
- 可重复施加：受害者重新入金后可再次被强制入队。

**边界声明**：`allowance` 本身已等价于"可动用份额"，所以重定向**不是越权**。本条的真实缺陷是**接口语义把"代客排队"与"代客收款"绑成一个函数**，使集成方（钱包 / 聚合器）误判风险等级。

### 4.3 F-06 全额赎回舍入 revert（Low）

`vault.redeem(balanceOf(self), ...)` 实测 revert `ERC4626ExceededMaxRedeem`，差 893 wei。根因：`maxRedeem` 用 `convertToShares(maxWithdraw)` 向下取整（`src:191-198`），而 `redeem` 要求 `shares ≤ maxRedeem`。M1 期间在 3 个测试里各撞到一次，属稳定可复现。影响：集成方按"全部份额"调用必然失败；建议按 `maxRedeem`/`previewRedeem` 取整退出。

---

## 5. 已证伪清单（不得再作为风险引用）

| # | 曾经的假设 | 结论 | 证据 |
|---|---|---|---|
| **X-01** | **协议费双扣**：`protocolFeeAccrued` 既从 `totalAssets()` 扣除，又占用 `availableFreeLiquidityForLP()` 的可提额度，导致 LP 被重复扣减 | **不成立** | 代数：`claim(x)` 后 `NAV' = (free−x)+R+F−(pf−x) = NAV`，`available' = (free−x)−(pf−x)−bd = available`；实测单位 NAV `1474999999999999` 提取前后逐 wei 相同（`HOLD-I-05` 两条对照 GREEN） |
| X-02 | `expireReservation` 的主要危害是"抢跑 `executeFill` 造成竞态" | **定性错误**，已替换为 F-04 的权限倒置 | `POC-TM-06` 三例 |
| X-03 | 头阻塞是"低成本外部 griefing" | **不成立**：需自持 ≈40% NAV 且同被托管 | `POC-TM-05::…headBlocksAffordableTailRequest` + 利用率上限推导 |

**同时确认为"设计内行为"（不列为缺陷，但需在报告中提示）**

- 队列不可取消（`queueCancellationPolicy() = "no_cancel_once_enqueued"`，政策明文）。
- `emergencyReleaseFill` 无视暂停（注释表明是逃生舱；但需与 F-01 合并看待）。
- 本人发起的入队可自选 `receiver`（合法能力，`HOLD-I-07` 对照组 GREEN）。

---

## 6. 严重性校准说明（为什么 CVSS 会骗人）

1. **F-01/F-02 的 CVSS 5.9 严重低估经济后果。** CVSS 把 `PR:H` 视为"需要高权限"，但在本系统里 `SETTLEMENT_ROLE` 只授予适配器，而适配器的判定完全来自跨链消息——**这是一条业务必需的、每天运转的路径**，不是"管理员后门"。一次消息层的错误或对端合约被攻破，即可造成全部 LP 本金损失。审计评级应为 **High**，并明确写"若治理与结算源为同一把密钥（`Q-01` 待确认），应上调至 Critical"。
2. **F-03 的 CVSS 8.1 主要来自无前置条件。** 楔子部分确实不需要攻击者；头阻塞部分需要资本。两者合并后取高值，但报告里必须分列，否则会把"自伤式行为"误读为"免成本攻击"。
3. **F-05 的 CVSS 7.1 高估了越权程度。** `allowance` 授予即等于授予动用权，因此更接近"接口设计缺陷 + 集成方风险"，审计评级 **Medium**。
4. **CVSS 无法表达"组合"**：F-05+F-03 的连环死锁、F-01+F-02 的套利闭环，单条分数都低于组合后果。这是本文按"链"组织、而非按条目罗列的原因。

---

## 7. M3 修复面建议（仅供决策，不含实现）

| ID | 最小修复面 | 语义变更？ |
|---|---|---|
| F-01 | ① loss / emergency 路径补"实际到账"校验（对齐 success 路径）；② 把 fee 校验从 stock 改为 flow（以调用前余额快照为基准）；③ 给 `netFeeIncomeAssets` 加合理性上限 | ③ 需治理定参 |
| F-02 | 随 F-01 自动关闭（同根因）；建议额外禁止"同一 fill 的 loss→success 往返" | 否 |
| F-03 | 三选一：**(a)** 允许部分支付（队首按 available 分片支付，剩余留在队首）；**(b)** 有界超时跳队并显式记账放弃顺序优先权；**(c)** 把 `badDebtReserve` 从 `totalAssets()` 扣除（NAV 与可提额度收敛）。另需给 `expiry` 加上界 | **是**（全部三种都是语义决策，须 Product Owner 拍板） |
| F-04 | ① `expireReservation` 增加 `globalPaused` 检查；② 把 `releaseReservation` 从 `reservePaused` 解绑 | ① 否 ② 是（改变 `reservePaused` 语义） |
| F-05 | 第三方发起时强制 `receiver == owner`，或拆分为 `requestRedeemFor` / `requestRedeemTo` | 是 |
| F-06 | 文档提示按 `maxRedeem` 退出；或调整 `maxRedeem` 取整方向 | 否 |

**修复顺序建议**：F-01 → F-03（楔子部分）→ F-04 → F-05 → F-03（头阻塞，需决策）→ F-06。

---

## 8. M1 未覆盖项（明确移交）

### 8.1 移交 M2 验证（有明确可利用性怀疑）

| # | 未覆盖项 | 为什么值得做 |
|---|---|---|
| U-01 | **TM-03c**：`_assertAccountingInvariants()` 只分别校验 `badDebt ≤ free`、`protocolFee ≤ free`，**不校验两者之和**（`src:622-629`）。理论上可达 `free=50, badDebt=50, protocolFee=50` 的合法状态：两条检查都过，但 `available = 0` 且 `NAV = 0`（份额价格归零） | 可直接抹平 LP 权益，且现有断言放行 |
| U-02 | **V-01 跨链重放反证**：replay key + CEI 顺序 + 域绑定 + fill 状态机四重，初看覆盖，但**未做反证测试** | 结论目前只靠阅读，不靠执行 |
| U-03 | **V-03 重入**：`forge build` lint 报 `requestRedeem` 在 `src:349` 外部调用处 `reentrancy-no-eth`、`processRedeemQueue` 循环内外部调用 | 仅工具提示，未验证 |
| U-04 | **TM-09 白名单绕过**：`_isTransferExempt` 对 `{0, this, queueManager}` 全放行（`src:611-616`） | 需尝试伪造 `from = address(this)` 的路径 |
| U-05 | **TM-07**：`executeFill` 不校验 `route.expiry`，过期预留仍可垫付 | 与 F-04 同区域，需确认是否可组合 |

### 8.2 移交 M2/M3 但优先级低（或依赖外部事实）

| # | 项 | 说明 |
|---|---|---|
| U-06 | TM-01 首存通胀 | `_decimalsOffset()=3` + 桶变量定价，初看缓解；未做攻击 POC |
| U-07 | TM-08 利用率口径 | 分母用已扣协议费的 `totalAssets()`，方向偏保守；未做参数矩阵 |
| U-08 | TM-11 托管份额守恒 | `balanceOf(vault) == Σ 队列 shares` 未做 fuzz |
| U-09 | TM-15 非 EVM 源链的 `sender` 解码 | 需确认是否支持非 EVM 源 |
| U-10 | TM-17 亏损后协议费锁死 | 仅可用性，低级 |
| U-11 | TM-18 `maxRequests` 无上限 | 仅 gas |
| U-12 | TM-19 `LaneVaultScaffold` 与主合约漂移 | 影响链下模型可信度 |
| U-13 | TM-20 部署脚本与密钥面 | 依赖运维事实 |
| U-14 | **TM-L01…L06 链下面**（CRE workflow / Flask 参数建议端点 / proof 写入 key 复用） | 本轮完全未读实现，仅按目录与 README 建模 |
| U-15 | **Q-01 角色集中度** | 生产是否四权分离、`0x703C…` 是否同时是部署者/治理/SentinelRegistry owner——**直接决定 F-01 的最终定级**，需项目方回答 |

---

## 9. 证据索引

| 测试文件 | 用例 | 结论 |
|---|---|---|
| `POC-00-HARNESS-readiness.t.sol` | 1 | 轨道自检 GREEN |
| `POC-TM-03-dual-measure-wedge.t.sol` | 3 | F-03b 成立 |
| `POC-TM-04-13-surplus-laundering.t.sol` | 3 | F-01 / F-02 成立 |
| `POC-TM-05-head-of-line-blocking.t.sol` | 4 | F-03a / F-03c 成立 |
| `POC-TM-06-pause-exceptions.t.sol` | 3 | F-04 成立 |
| `POC-TM-10-forced-enqueue.t.sol` | 3 | F-05 成立 |
| `HOLD-I-02-TM12-accounting-balance-decoupling.t.sol` | 3（2R/1G） | F-01a |
| `HOLD-I-02-STRICT-fee-must-be-funded.t.sol` | 3（2R/1G） | F-01b |
| `HOLD-I-04-queue-liveness.t.sol` | 2（1R/1G） | F-03a 活性 |
| `HOLD-I-05-nav-versus-withdrawable.t.sol` | 3（1R/2G） | F-03b + X-01 证伪 |
| `HOLD-I-06-pause-freeze.t.sol` | 3（2R/1G） | F-04 |
| `HOLD-I-07-forced-enqueue-receiver.t.sol` | 2（1R/1G） | F-05 |

**统计**：`_poc_` 6 文件 / 17 用例全 GREEN；`_holds_` 6 文件 / 16 用例（9 RED、7 GREEN 对照）。
（更正：前一轮汇报中"9 RED / 8 GREEN"为口算错误，实际对照为 7 例。）

---

## 10. 给项目方的三句话

1. **真正的单点在 `SETTLEMENT_ROLE`，不在 admin。** 非可升级 + 两步 admin 移交保护不了 LP——结算消息的签发权可以重估 NAV、伪造收入、并把价值切片转走。
2. **"总量守恒"不等于"分配正确"。** F-02 的利润完全来自份额间的再分配，任何只看 `balanceOf` 与总账的检查都会给出虚假的安全感。
3. **退出通道是三条缺陷共享的同一处软肋**（头阻塞 + 坏账楔子 + 无超时），单独修任何一条都不够，必须先决定"部分支付 / 超时跳队 / 楔子并入 NAV 扣除"三选一的语义。

---

## 11. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-12-04 | v1 | M1 收口：6 条合并缺陷、2 条攻击链、3 条证伪、15 条未覆盖移交 |
