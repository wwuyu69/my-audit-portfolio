# F-03 修复报告 — 有界超时跳队 (b) + 坏账出表 (c)

> 修复对象：`src/` @ commit `0fa34a2` → 修复实现 `src_fixed/`
> 决策依据：[`F-03-change-proposal.md`](F-03-change-proposal.md)（D-1…D-4 已批准）
> 完成日期：2026-12-04 · 阶段：M3
> **`src/` 全程零修改**：4 个文件 SHA-256 与 M0 基线逐字节一致

---

## 0. 一页结论

| 项 | 结果 |
|---|---|
| F-03(a) 头阻塞（短时） | **保留**（设计如此）：7 天内仍严格 FIFO |
| F-03(b) 无界冻结 | **已消除**：超时后头部让路，`POC-TM-05` 长时用例转 RED |
| F-03(c) 坏账楔子 | **已消除**：`wedge == 0`，`HOLD-I-05` 由 RED 转 GREEN |
| U-01（专项之和超 free） | **已闭合**：新增 `earmarks_exceed_free_liquidity` 检查 |
| 双轨总量 | `_poc_fixed` 3 PASS / **10 FAIL（= 阻断）**；`_holds_fixed` **24/24 GREEN** |
| 代码增量 | `LaneQueueManager` +100/−32（92→147 行）；`LaneVault4626` +114/−14 |

---

## 1. 代码改动总览

| 文件 | 变化 | 内容 |
|---|---|---|
| `src_fixed/LaneQueueManager.sol` | **重写** 92 → 147 行 | 三态队列、固化 `deadline`、`forfeit` / `remove` / `peekFrom`、`pending` 计数 |
| `src_fixed/LaneVault4626.sol` | +114 / −14 | (b) 两遍扫描 + `queueTimeout`；(c) `totalAssets` 扣除 `P+B`、insolvent 守卫、专项和校验 |

累计（含 F-01 / F-04 补丁）后金库文件 635 → 735 行。

---

## 2. (b) 有界超时跳队

### 2.1 语义

| 时点 | 行为 |
|---|---|
| `t < deadline` | 严格 FIFO。头部付不起 → 整批停止（与旧版一致） |
| `t ≥ deadline` 且付不起 | 头部 → `Forfeited`（打标 + `PriorityForfeited` 事件），不再阻塞；队列继续向后看 |
| 任意时刻付得起 | 支付（Pass 1 优先给 `Pending`，Pass 2 兜底给 `Forfeited`） |
| 治理改 `queueTimeout` | 只影响此后入队的请求（`deadline` 已固化） |

### 2.2 实现要点

- **Pass 1**：`while (processed < maxRequests)`，`peek()` 只返回 `Pending`；到期付不起 → `forfeit` + `continue`；未到期 → `break`。
- **Pass 2**（仅当 Pass 1 零进展）：从 `headRequestId` 起扫描 `Forfeited`，**付不起就跳过继续扫**（相比提案的"遇到即停"更彻底，避免二级阻塞）。
- `remove` 声明为 `public`（内部复用需要；`external` 在合约内不可见）。
- `pendingCount()` 由 `tail − head + 1` 推算改为读取 `pending` 计数器（任意位置删除后仍准确）。

### 2.3 实测行为

| 场景 | 结果 | 证据 |
|---|---|---|
| 6 天（未到期） | `processed = 0`，两条仍 Pending | `HOLD-F03b::beforeDeadline_strictFifoPreserved` |
| 8 天（已到期） | 头部 `Forfeited`，尾部 50k 被支付，`pending = 1` | `::afterDeadline_headForfeitedAndTailPaid` |
| 释放预留后 | 第 2 遍把放弃者付掉，队列排空 | `::forfeitedRequestPaidWhenLiquidityReturns` |
| 治理降超时至 1 天 | 已在队请求仍按原 7 天判定 | `::deadlineIsFixedAtEnqueue` |

---

## 3. (c) 坏账出表

### 3.1 公式

```
totalAssets() = (F + R + I) − (P + B)      // 饱和：P+B ≥ gross 时返回 0
available     = F − (P + B)                 // 不变
⇒ totalAssets() == available + R + I        // 新不变量 I-08a
```

### 3.2 数值影响（`HOLD-I-08` 实测）

| 指标 | 修复前 | 修复后 |
|---|---|---|
| NAV（存 100k，fee 50k，cut 10%） | 150,000e18 | **145,000e18** |
| available | 145,000e18 | 145,000e18（不变） |
| 楔子 `NAV − available` | 5,000e18 | **0** |
| `maxWithdraw`（全部份额） | 145,000e18 < NAV | **145,000e18 == NAV** |

| 经济语义 | 修复前 | 修复后 |
|---|---|---|
| 每笔费用对 NAV 的贡献 | `fee × (1 − ε)` | `fee × (1 − ε − 10%)` |
| 亏损时坏账储备的作用 | 只释放可提额度，NAV 全额下跌 | **真实冲抵**：60k 全损 + 5k 储备 → NAV 仅跌 55k |
| 最后离场者 | 独自承担整块楔子 | 与其他人同比例 |

### 3.3 U-01 闭合

新增 `_assertAccountingInvariants()` 第三项检查：

```solidity
if (protocolFeeAccruedAssets + badDebtReserveAssets > freeLiquidityAssets) {
  revert InvariantViolation("earmarks_exceed_free_liquidity");
}
```

原先只分别校验 `B ≤ F`、`P ≤ F`，允许 `P + B > F` 的"NAV 归零但两条检查都过"的状态。现已 fail-closed。

### 3.4 insolvent 守卫

| 位置 | 行为 |
|---|---|
| `maxDeposit` / `maxMint` | `totalSupply != 0 && totalAssets == 0` → 返回 0（ERC-4626 合规） |
| `deposit` / `mint` | 同条件下 `revert VaultInsolvent()`（防止绕过视图的集成） |

> **诚实说明**：该分支在当前参数下**不可由公开路径到达**——因为新增的 `P + B ≤ F` 保证 `totalAssets ≥ R + I`，要归零必须 `R = I = 0` 且 `P + B == F`，而所有改变 `F` 的路径（withdraw / processQueue / 亏损）都受 `available` 约束。因此它是**纵深防御**，`HOLD-I-08::insolvencyGuardDoesNotBlockHealthyVault` 验证的是"不误伤"，而非"能触发"。这是比"构造一个不可达状态"更强的结论。

---

## 4. 四套双轨比对

| 套件 | 被测实现 | PASS | FAIL | 语义 |
|---|---|---|---|---|
| `test/_poc_/` | `src/`（原始） | **17** | 0 | 攻击/故障全部可复现 |
| `test/_holds/` | `src/`（原始） | 7（对照） | **9** | 性质不成立（RED 即缺陷证据） |
| `test/_poc_fixed/` | `src_fixed/` | 3 | **10** | 攻击被阻断（RED）；3 个 GREEN 属设计保留 |
| `test/_holds_fixed/` | `src_fixed/` | **24** | 0 | 全部性质成立 |

### 4.1 `_poc_fixed` 逐条阻断映射（13 例）

| 用例 | 结果 | 阻断原因 |
|---|---|---|
| `POC-TM-03::wedgeEqualsBadDebtReserve…` | **FAIL** | 楔子已为 0（`available == NAV`），用例前提消失 |
| `POC-TM-03::firstExitFullNavLastExitAbsorbsWedge` | **FAIL** | 不再有先手抽税，两 LP 同比例 |
| `POC-TM-03::wedgePermanentlyBlocksLastRedemption` | **FAIL** | 楔子不再永久卡住队首 |
| `POC-TM-04::surplusPaysFabricatedFee` | **FAIL** `InvalidAmount()` | F-01 费用上限拦截 |
| `POC-TM-04::closedLoop_navSandwich` | **FAIL** `InvalidAmount()` | 同上，套利链断裂 |
| `POC-TM-04::surplusBecomesClaimableProtocolFee` | **FAIL** `InvalidAmount()` | 同上 |
| `POC-TM-05::blockSurvivesRepeatedProcessing` | **FAIL** | 7 天后让路，25 天冻结消失 |
| `POC-TM-05::maxExpiryReservation…` | **FAIL** | 超时机制破解 `uint64.max` 永久冻结 |
| `POC-TM-06::strangerUnwindsRouteWhilePaused` | **FAIL** `GlobalPaused()` | F-04 冻结语义 |
| `POC-TM-06::reservePausedBlocksOperator…` | **FAIL** | F-04 解绑，运营者恢复撤销权 |
| `POC-TM-05::headBlocksAffordableTailRequest` | PASS | **设计保留**：7 天内严格 FIFO 仍会阻塞 |
| `POC-TM-05::lotsLackExitRoute` | PASS | **设计保留**：队列仍不可取消 |
| `POC-TM-06::emergencyReleaseWritesLossWhilePaused` | PASS | **设计保留**：逃生舱（Q-03） |

### 4.2 `_holds_fixed` 逐条翻转（24 例）

| 组 | 用例数 | 状态 | 说明 |
|---|---|---|---|
| `HOLD-I-05`（镜像，断言未改） | 3 | **RED→GREEN** | `maxWithdraw == previewRedeem` 成立 |
| `HOLD-I-06`（镜像，断言未改） | 3 | **RED→GREEN** | 暂停冻结 + 撤销权 |
| `HOLD-F01`（翻译版） | 7 | GREEN | 费用/回收必须由真实流入支撑 |
| `HOLD-I-08`（新增） | 5 | GREEN | NAV 分解、费用口径、亏损冲抵、专项上限、守卫不误伤 |
| `HOLD-F03b`（新增） | 4 | GREEN | 有界性与留痕 |
| `RESIDUAL-F01`（说明书） | 2 | GREEN | 盈余仍在但已惰性化 |

**镜像可审计性**：`HOLD-I-05`、`HOLD-I-06`、`POC-TM-03/04/05/06` 与原文件差异仅 import 行（2–4 行），已逐行 `Compare-Object` 核验。

---

## 5. 残余风险（必须进最终报告）

| # | 残余 | 现状 | 处置 |
|---|---|---|---|
| R-1 | **账上有币、账下无主**（surplus） | 写损不动币 → 盈余恒在（实测 60k），但**不可被认领** | 按 D-3/(iii) 接受为惰性尘埃；披露为架构级限制 |
| R-2 | 短时头阻塞 | 7 天内仍可能整批停摆 | 设计保留；链下监控应在队列等待 > 3 天时告警 |
| R-3 | 队列不可取消 | 被强制入队者仍无法撤回 | 属 v1 政策（`no_cancel_once_enqueued`）；F-05 修复中一并评估 |
| R-4 | 暂停期仍可紧急写损 | `emergencyReleaseFill` 不查 `globalPaused` | 设计保留（逃生舱），依赖 F-01 的净流入校验兜底 |
| R-5 | `(c)` 一次性 NAV 下调 | 份额价格统一下调 `B/NAV` | 本仓库视为未上线（D-3），无需迁移；若有 TVL 需公告 + 快照 |
| R-6 | `LaneQueueManager` 不可升级 | `(b)` 上线后不可回滚 | 部署前完成四套双轨验证；建议先 `(b)` 后 `(c)` 分两次上线 |

---

## 6. 接口 / ABI 变更清单

| 变更 | 类型 | 消费方 |
|---|---|---|
| `LaneQueueManager.enqueue(owner, receiver, shares, deadline)` | 签名变更 | 仅金库 |
| `RedeemRequest` 增加 `deadline`、`status` | 结构变更 | `getRequest` 读取方、索引器 |
| `pendingCount()` 语义 → 存活条目数 | 语义变更 | CRE `queue-monitor` |
| `peek()` 语义 → 第一个 `Pending` | 语义变更 | 外部读取方 |
| 新增 `peekFrom(startId, status)` / `forfeit(id)` / `remove(id)` | 新增 | 金库 |
| 新增事件 `PriorityForfeited` / `QueueTimeoutUpdated` | 新增 | 索引器 / 告警 |
| `totalAssets()` 改为扣除 `P + B` | **计价变更** | 所有 NAV 读取方、前端、CRE |
| 新增错误 `VaultInsolvent` / `QueueTimeoutTooShort|TooLong` | 新增 | 集成方错误处理 |

---

## 7. 部署建议

1. **分两次上线**：先 `(b)`（不动计价，风险可控），观察 ≥ 1 个结算周期；再 `(c)`（一次性 NAV 下调，需公告）。
2. **上线前**：跑满四套双轨，并额外用 10,000 fuzz runs 跑 `HOLD-F03b` 与 `HOLD-I-08`。
3. **上线后监控**：
   - `PriorityForfeited` 事件出现 → 说明有 LP 排队超 7 天，需人工介入；
   - `queueTimeout` 与 `emergencyReleaseDelay` 的比值（建议 7d / 3d）；
   - `badDebtReserveAssets` 增长曲线（现为 off-NAV，需独立监控）。

---

## 8. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-12-04 | v1 | F-03 (b)+(c) 完成；四套双轨比对；残余风险 6 条 |
