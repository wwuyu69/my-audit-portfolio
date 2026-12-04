# F-03 变更提案（Change Proposal）— 有界超时跳队 + 坏账出表

> 状态：**待批准**（批准后方可写入 `src_fixed/`）
> 关联：[`M1-findings-merged.md`](M1-findings-merged.md) F-03、F-03a/b/c、U-01(TM-03c)
> 决策依据：Product Owner 已选定 **(b) 有界超时跳过 + (c) 坏账从 `totalAssets()` 扣除**；**(a) 部分支付分片不引入**。
> 基线：`src/` commit `0fa34a2`，`src_fixed/` 已含 F-01、F-04 补丁。

---

## 0. 一页摘要

| 子项 | 改动实质 | 用户可感知？ | 是否改语义 |
|---|---|---|---|
| **(c) 坏账出表** | `totalAssets()` 改为扣除 `badDebtReserve`，NAV 一次性下调 `B`，之后每笔费用收入的 10% 不再计入 LP 净值 | **是**：份额价格在切换时统一下调 `B/NAV`；此后 LP 收益下降 `badDebtReserveCutBps` | **是（经济模型）** |
| **(b) 有界超时跳队** | 请求入队时固化 `deadline = now + 7d`；到期且仍不可支付 → 放弃优先级（打标 + 事件），不再阻塞后续请求 | **是**：队列可能出现"后进先出"的局部乱序，但有事件可审计 | **是（公平性语义）** |

**两句话的因果**：没有 (c)，(b) 跳队跳掉的只是"付不起的头部"，尾部照样被坏账楔子卡死；没有 (b)，(c) 只消除了楔子，`reserved/inFlight` 造成的暂时性头阻塞依然存在。两者互补，缺一不可。

---

## 1. (c) 坏账出表：数学影响

### 1.1 符号

| 符号 | 含义 | 现取值 |
|---|---|---|
| `F` | `freeLiquidityAssets` | — |
| `R` | `reservedLiquidityAssets` | — |
| `I` | `inFlightLiquidityAssets` | — |
| `P` | `protocolFeeAccruedAssets` | 0（默认 bps=0） |
| `B` | `badDebtReserveAssets` | 累计费用的 10% |
| `G` | `F + R + I`（毛资产） | — |
| `S` | `totalSupply` | — |

### 1.2 公式变化

```
现状：  A_old = G − P
提案：  A_new = G − P − B
差值：  ΔA   = −B          （恒为负，一次性、永久的账面下调）

份额价格：
  p_old = A_old / S
  p_new = (A_old − B) / S = p_old × (1 − B / A_old)
```

**关键恒等式（提案后）**：

```
A_new = (F − P − B) + R + I = availableFreeLiquidityForLP() + R + I
⇒ 楔子 W_new = A_new − available = R + I          （B 造成的楔子归零）
```

这正是 (c) 的目的：把"计入 NAV 却不可兑现"的部分从 `B` 转移到 `R + I`，而后者是**有明确经济含义的临时占用**（已承诺给某条路由 / 已垫付待结算）。

### 1.3 对 LP 的影响：一次性统一下调，而非按离场顺序抽税

| 维度 | 现状（B 计入 NAV） | 提案后（B 出表） |
|---|---|---|
| 切换瞬间 | — | 全体 LP 份额价格统一下调 `B/A_old` |
| 单个 LP 账面损失 | 取决于离场顺序：先走者全额、最后一人吃满 | `s × B / S`（严格按份额比例，与顺序无关） |
| 最后离场者 | 可能 100% 无法兑现 | 与其他人同比例，仍可按 `available` 正常退出 |
| 新人入场价格 | 含 `B`（为自己拿不到的部分付费） | 不含 `B`（定价与可兑现性一致） |

**worked example（即 `POC-TM-03` 场景）**：存入 100k，结算 principal 50k + fee 50k，`badDebtCut = 1000`：

```
F = 150,000   R = 0   I = 0   P = 0   B = 5,000   S = 100,000 份额（1:1 口径）

现状：A_old = 150,000 → p = 1.50，available = 145,000，楔子 = 5,000
提案：A_new = 145,000 → p = 1.45，available = 145,000，楔子 = 0
      统一下调 5,000 / 150,000 = 3.33%
      LP1（50% 份额）：75,000 → 72,500
      LP2（50% 份额）：75,000 → 72,500   ← 不再出现"一个 75k 一个 70k"
```

### 1.4 费用累积路径的变化（长期影响）

设单笔结算费用收入 `f`，`badDebtCutBps = 1000`（10%），`protocolFeeBps = ε`：

```
现状：ΔA_old = f × (1 − ε)
提案：ΔA_new = f × (1 − ε − 0.1)
```

⇒ **LP 对每笔费用的分成从 `(1−ε)` 降为 `(1−ε−10%)`**。这不是 bug，而是把"坏账储备"从"LP 的钱临时被圈住"改成"LP 支付的保险费"。

**同时它修好了另一个语义漏洞**：现状下 `badDebtReserve` 吸收亏损时只释放可提额度、NAV 仍按全额下跌（`src:530-535`），名不副实。提案后：

```
亏损结算（principal = P₀，recovered = r，吸收 absorb = min(B, P₀−r)）：
现状：ΔA_old = −(P₀ − r)                     ← 缓冲完全没帮上 NAV
提案：ΔA_new = −(P₀ − r) + absorb            ← 缓冲真正冲抵了净值损失
```

worked example：`F=100k, B=10k, S=100k`（`A_old=100k, A_new=90k`），发生 40k 全损：

```
现状：A 100,000 → 60,000   跌 40,000
提案：A  90,000 → 60,000   跌 30,000（B 冲抵 10,000）
```

**结论：提案后 `badDebtReserve` 才真正成为保险基金（收保费、赔损失），现状只是一个锁死现金的口袋。**

### 1.5 边界与风险（必须写进实现）

| # | 边界 | 处理 |
|---|---|---|
| C-1 | `P + B > G` 时下溢 | `totalAssets()` 必须用饱和算术：`if (P + B >= G) return 0;`。顺带**闭合 U-01/TM-03c**（现状只分别校验 `B ≤ F`、`P ≤ F`，不校验二者之和，`src:622-629`） |
| C-2 | `A_new = 0` 且 `S > 0`（资不抵债） | `convertToShares` 会按 `_decimalsOffset=3` 给出极不合理的兑换率。**建议新增守卫**：`totalAssets()==0 && totalSupply()>0` 时拒绝 `deposit/mint`（视同 insolvent），或至少让 `maxDeposit/maxMint` 返回 0 |
| C-3 | 切换时点的一次性下调 | 对已上线部署是一次**未预告的净值下调**，必须提前公告（建议同步快照并公布 `B/A`）；对未上线部署无影响 |
| C-4 | `maxWithdraw` 语义 | 公式不变（`min(previewRedeem, available)`），但 `previewRedeem` 变小后二者自动收敛，F-03b 的"最后一人吃满"消失 |
| C-5 | 与 F-01 补丁的关系 | 无冲突：`fillBalanceAtExecute` 校验的是**余额增量**，与 NAV 公式正交 |

### 1.6 `totalAssets()` 目标实现

```solidity
function totalAssets() public view override returns (uint256) {
  uint256 gross = freeLiquidityAssets + reservedLiquidityAssets + inFlightLiquidityAssets;
  uint256 earmarked = protocolFeeAccruedAssets + badDebtReserveAssets; // F-03(c)
  if (earmarked >= gross) return 0;                                    // 饱和，防下溢
  return gross - earmarked;
}
```

> 注意：`availableFreeLiquidityForLP()` **不变**（它本来就同时扣 `P` 与 `B`），改动后
> `A_new == available + R + I` 成为可断言的不变量（新增 HOLD 靶点 I-08）。

---

## 2. (b) 有界超时跳队：状态机设计

### 2.1 设计目标与不可妥协项

1. **有界**：任何请求最多阻塞他人 `timeout`（默认 7 天），之后必须让路。
2. **显式记账**：让路必须留痕（状态标记 + 事件），可被链下审计与 CRE 监控读取。
3. **不没收资产**：放弃的是**顺序优先权**，不是本金；该请求仍会被支付，只是不再优先。
4. **不引入部分支付**（(a) 已被否决）：单笔请求要么整笔支付，要么继续排。
5. **超时参数对已在队请求不可追溯变更**：`deadline` 在入队时固化。

### 2.2 状态机

```
                    enqueue(owner, receiver, shares)
                                 │
                                 ▼
                        ┌─────────────────┐
                        │    PENDING      │  deadline = now + queueTimeout（固化）
                        │  （严格 FIFO）   │
                        └────┬───────┬────┘
              affordable │    │       │ deadline 到期 且 不可支付
                         │    │       ▼
                         │    │  ┌──────────────────┐
                         │    │  │   FORFEITED      │  priorityForfeited = true
                         │    │  │  （不再阻塞他人） │  emit PriorityForfeited
                         │    │  └────┬─────────────┘
                         │    │       │ 任意时刻 affordable
                         ▼    ▼       ▼
                        ┌─────────────────┐
                        │    PROCESSED    │  burn + transfer（沿用现有逻辑）
                        └─────────────────┘

不变式：
  Q1  pending == 队列中 status != PROCESSED 的条目数
  Q2  存在未放弃的条目时，处理顺序严格按 requestId 升序（FIFO 不变）
  Q3  FORFEITED 条目不参与"头部阻塞"判定
  Q4  deadline 一经入队不可变
```

### 2.3 契约改动（`LaneQueueManager`）

**存储**

```solidity
enum RequestStatus { None, Pending, Forfeited, Processed }   // 新增 None 以区分"不存在"

struct RedeemRequest {
  uint256 requestId;
  address owner;
  address receiver;
  uint256 shares;
  uint64  enqueuedAt;
  uint64  deadline;          // 新增：now + queueTimeout，入队时固化
  RequestStatus status;      // 新增
}

uint256 public headRequestId;   // 语义改为"扫描起点"（可能指向已删除槽位）
uint256 public tailRequestId;   // 语义不变（最大已分配 id）
uint256 public pending;         // 新增：存活条目计数（取代 tail-head+1）
```

**函数**

| 函数 | 可见性 | 说明 |
|---|---|---|
| `enqueue(owner, receiver, shares, deadline)` | `onlyVault` | 增加 `deadline` 入参；`status = Pending`；`pending++` |
| `peek()` | `view` | 从 `headRequestId` 起找**第一个 `Pending` 且未放弃**的条目；无则返回 `(false, empty)` |
| `peekForfeited()` | `view` | 从 `headRequestId` 起找第一个 `Forfeited`；供第二遍扫描 |
| `getRequest(id)` | `view` | 返回完整结构（含 `status`/`deadline`）；不存在时 `status == None` |
| `forfeit(id)` | `onlyVault` | 要求 `status == Pending` 且 `now >= deadline`；置 `Forfeited`；**不删数据**；`pending` 不变；emit |
| `remove(id)` | `onlyVault` | 任意位置删除（置 `None` 并 `delete` 字段）；`pending--`；`id == headRequestId` 时前移 |
| `pendingCount()` | `view` | 返回 `pending` |

> **为什么允许任意位置删除**：第二遍扫描要支付"被跳过的"请求，必须能定点清除；这也顺手解决了"头部删除 + 尾部追加"会导致 id 复用或空洞计数错误的问题。

**事件**

```solidity
event Enqueued(uint256 indexed requestId, address indexed owner, address indexed receiver, uint256 shares, uint64 deadline);
event PriorityForfeited(uint256 indexed requestId, address indexed owner, uint64 enqueuedAt, uint64 forfeitedAt);
event Dequeued(uint256 indexed requestId, address indexed owner, address indexed receiver, uint256 shares);
```

### 2.4 处理循环（`LaneVault4626.processRedeemQueue`）

```solidity
function processRedeemQueue(uint256 maxRequests) external nonReentrant onlyRole(OPS_ROLE) returns (uint256 processed) {
  _requireNotGlobalPaused();
  if (maxRequests == 0) revert InvalidAmount();

  // 第 1 遍：严格 FIFO。只有"未放弃"的条目可以阻塞整批；
  //         到期且不可支付者 → forfeit 后继续（不支付，不阻塞）。
  // 第 2 遍：仅当第 1 遍无进展时执行，尝试支付已放弃的条目（best-effort）。
  for (uint256 pass = 0; pass < 2 && processed < maxRequests; pass++) {
    while (processed < maxRequests) {
      (bool exists, LaneQueueManager.RedeemRequest memory req) =
        pass == 0 ? queueManager.peek() : queueManager.peekForfeited();
      if (!exists) break;

      uint256 assetsDue = previewRedeem(req.shares);
      if (assetsDue > availableFreeLiquidityForLP()) {
        if (pass == 0 && !req.priorityForfeited && block.timestamp >= req.deadline) {
          queueManager.forfeit(req.requestId);      // 让路 + 留痕
          continue;                                  // 继续看下一个
        }
        break;                                       // 未到期 → 严格 FIFO，整批停止
      }

      queueManager.remove(req.requestId);
      _burn(address(this), req.shares);
      freeLiquidityAssets -= assetsDue;
      IERC20(asset()).safeTransfer(req.receiver, assetsDue);
      processed += 1;
      emit RedeemQueueProcessed(req.requestId, req.receiver, req.shares, assetsDue);
    }
  }
  _assertAccountingInvariants();
}
```

**为什么要两遍**：第 1 遍保证"守规矩的人按序拿钱"；第 2 遍保证"放弃优先级的人不会被永久饿死"。两遍合计仍受 `maxRequests` 约束（gas 有界）。

**为什么第 2 遍只在第 1 遍零进展时跑**：避免"放弃者抢在守规矩者前面拿钱"的观感问题——只有当队列真的付不出任何 `Pending` 条目时，才轮到 `Forfeited`。

### 2.5 超时参数

| 项 | 取值 | 说明 |
|---|---|---|
| 默认 | `7 days` | 与 `emergencyReleaseDelay` 同数量级 |
| 可配置 | `setQueueTimeout(uint64)`，`GOVERNANCE_ROLE`，范围 `[1 day, 30 days]` | 与 `setEmergencyReleaseDelay` 风格一致（`src:595-600`） |
| 生效方式 | 入队时写入 `deadline` | 治理改参**不影响**已在队请求（Q4 不变式） |

### 2.6 gas 与复杂度

| 操作 | 现成本 | 提案后 | 说明 |
|---|---|---|---|
| `enqueue` | ~86k | ~+20k | 多写 2 个 slot |
| `peek` | O(1) | O(k)，k = 连续空洞数 | 空洞仅出现在已处理/已放弃位置；`headRequestId` 在处理时前移，k 通常为 0–2 |
| `processRedeemQueue`（每笔） | ~90k | ~+15k | 多一次 `remove` 的 SSTORE 清零返还 |
| 最坏循环 | `maxRequests` | `2 × maxRequests` | OPS 可自行调小 |

### 2.7 集成影响（必须同步告知）

| 消费方 | 影响 |
|---|---|
| CRE `queue-monitor`（读 `pendingCount`、`peek`） | `pendingCount` 语义从"id 区间长度"变为"存活条目数"；`peek` 语义变为"第一个未放弃条目"。需同步升级读取逻辑 |
| 钱包/聚合器 | 新增 `PriorityForfeited` 事件需被索引；`RedeemQueued` 增加 `deadline` 字段（ABI 变更） |
| 子图/索引器 | `RedeemRequest` 结构变更，`getRequest` 返回字段增加 |

---

## 3. 具体代码修改点

### 3.1 `src_fixed/LaneQueueManager.sol`（重写，约 91 → 150 行）

| # | 位置 | 改动 |
|---|---|---|
| Q-1 | `enum` 新增 | `RequestStatus { None, Pending, Forfeited, Processed }` |
| Q-2 | `struct RedeemRequest` | 增加 `uint64 deadline;`、`RequestStatus status;`；新增只读视图 `priorityForfeited()`（`status == Forfeited`，保持旧 ABI 兼容） |
| Q-3 | 状态变量 | 新增 `uint256 public pending;`；`headRequestId`/`tailRequestId` 语义注释更新 |
| Q-4 | `enqueue` | 签名加 `uint64 deadline`；`status = Pending`；`pending++` |
| Q-5 | `peek` | 改为从 `headRequestId` 起跳过 `None`/`Forfeited`，只返回 `Pending` |
| Q-6 | 新增 `peekForfeited` | 从 `headRequestId` 起返回第一个 `Forfeited` |
| Q-7 | 新增 `forfeit(uint256)` | `onlyVault` + `status == Pending` + `block.timestamp >= deadline`；置 `Forfeited`；emit `PriorityForfeited` |
| Q-8 | 新增 `remove(uint256)` | `onlyVault`；任意位置；`status = None`；`delete _requests[id]`；`pending--`；若删的是 `headRequestId` 则前移一位 |
| Q-9 | `dequeue` | 保留为 `remove(headRequestId)` 的兼容包装（旧调用点/工具不破） |
| Q-10 | `pendingCount` | 改为 `return pending;`（删除 `tail-head+1` 推算） |

### 3.2 `src_fixed/LaneVault4626.sol`

| # | 位置（基线行号） | 改动 |
|---|---|---|
| V-1 | `totalAssets()` `src:164-170` | 按 §1.6 改为扣除 `P + B`，加饱和分支 |
| V-2 | `requestRedeem` `src:334-351` | `enqueue` 调用增加 `deadline = uint64(block.timestamp + queueTimeout)` |
| V-3 | `processRedeemQueue` `src:353-380` | 替换为 §2.4 的两遍扫描循环 |
| V-4 | 新增存储 | `uint64 public queueTimeout = 7 days;` |
| V-5 | 新增函数 | `setQueueTimeout(uint64)`，`GOVERNANCE_ROLE`，`[1 day, 30 days]`，emit `QueueTimeoutUpdated` |
| V-6 | 新增错误 | `QueueTimeoutTooShort()`、`QueueTimeoutTooLong()` |
| V-7 | `_assertAccountingInvariants` `src:622-629` | 增加 `if (protocolFeeAccruedAssets + badDebtReserveAssets > freeLiquidityAssets) revert InvariantViolation("earmarks_exceed_free");`（闭合 U-01） |
| V-8 | `maxDeposit` / `maxMint` `src:173-182` | 增加 C-2 守卫：`totalAssets()==0 && totalSupply()>0` 时返回 0 |
| V-9 | `previewRedeemOutcome` / `previewWithdrawOutcome` `src:211-225` | **不改**（已基于 `previewRedeem` 与 `available`） |
| V-10 | `availableFreeLiquidityForLP` `src:200-206` | **不改** |

### 3.3 不改动项（明确划线）

- 不引入部分支付（(a) 已否决）：`assetsDue > available` 一律整笔不付。
- 不改变 `RedeemQueue` 的"不可主动取消"政策（`no_cancel_once_enqueued`）：放弃的是优先级，不是撤回权。
- 不改变 `_decimalsOffset = 3`。
- 不改变结算侧（F-01 已修）与暂停语义（F-04 已修）。

---

## 4. 测试影响矩阵

| 用例 | 现状 | 提案后预期 | 处理方式 |
|---|---|---|---|
| `POC-TM-03::wedgeEqualsBadDebtReserveAndIsUnreachable` | GREEN（wedge=5k） | **失效**：wedge 应为 0 | 改写为回归断言：`wedge == 0` 且 `maxWithdraw == previewRedeem` |
| `POC-TM-03::firstExitFullNavLastExitAbsorbsWedge` | GREEN | **失效**：不再有先手抽税 | 改写为"两名 LP 均等受损"的断言 |
| `POC-TM-03::wedgePermanentlyBlocksLastRedemption` | GREEN | 仍可能 GREEN（取决于 `R/I`），但不再由 `B` 触发 | 保留但改注 `B=0` 场景 |
| `HOLD-I-05::fullShareValueMustBeWithdrawable` | RED | **GREEN** | 直接复用（import 镜像） |
| `HOLD-I-04::partialLiquidityMustProgress` | RED | 7 天后 **GREEN**；7 天内仍 RED | 复制为两个用例（未到期 RED / 到期 GREEN） |
| `POC-TM-05::headBlocksAffordableTailRequest` | GREEN | 未超时时仍 GREEN（符合设计） | 保留；新增"到期后可推进"用例 |
| `POC-TM-05::maxExpiry…` | GREEN | 不变（属 TM-06 范畴） | 保留 |
| `RESIDUAL-F01` | GREEN | 不变（盈余与 NAV 公式正交） | 保留 |
| 新增 `HOLD-I-08`（建议） | — | 断言 `totalAssets() == available + R + I` | 新增 |

---

## 5. 风险与回滚

| 风险 | 影响 | 缓解 |
|---|---|---|
| NAV 一次性下调引发挤兑 | 切换后 LP 集中赎回，队列承压 | 先部署 (b) 超时机制，再单独上线 (c)；公告 ≥ 7 天 |
| `deadline` 固化导致治理失去应急手段 | 极端场景无法提前解冻 | 保留 `emergencyReleaseFill` 与 `globalPaused`；(b) 不提供"提前放弃"入口 |
| 两遍扫描 gas 翻倍 | 大 `maxRequests` 可能 OOG | 建议 OPS 将 `maxRequests` 从 1000 降到 ≤ 50 |
| 事件 ABI 变更 | 索引器/前端断裂 | 主版本号变更 + 变更公告 |
| `totalAssets()==0` 的兑换率异常 | 新人以极低价格接盘 | C-2 守卫（V-8） |

**回滚**：`src_fixed/` 与原文件并存，回滚 = 切回 `src/`（零成本）。`LaneQueueManager` 为不可升级合约，**上线后不可回滚**——这是本提案唯一不可逆面，须在部署前完成全部验证。

---

## 6. 需要你拍板的 4 个决策点

| # | 决策 | 我的建议 |
|---|---|---|
| **D-1** | 超时值是否固定 7 天（不可配），还是 1–30 天可配？ | **可配 + 入队固化**（§2.5）：生产环境 7 天，紧急时可下调 |
| **D-2** | 第 2 遍（支付已放弃条目）是否保留？ | **保留**：否则放弃者可能永久饿死，等于变相没收 |
| **D-3** | `(c)` 上线是否接受一次性 NAV 下调并提前公告？ | 若为**未上线**部署，直接采用；若已有 TVL，建议走"公告 + 快照 + 分批" |
| **D-4** | C-2 守卫采用"拒绝存款"还是"仅 `maxDeposit` 返回 0"？ | **两者都做**：视图返回 0（ERC-4626 合规）+ 入口显式 revert（防绕过视图的集成） |

---

## 7. 批准后的实施顺序（预估）

1. 先落 `(b)` 的队列改造 + 新增 3 个 HOLD（到期前 RED / 到期后 GREEN / 放弃留痕），此时 `(c)` 未上，`POC-TM-03` 仍 GREEN。
2. 再落 `(c)`，改写 `POC-TM-03` 为回归，`HOLD-I-05` 转 GREEN。
3. 全量双轨回归：`_poc_`（17）+ `_holds_`（9R/7G）+ `_poc_fixed` + `_holds_fixed` 四套并存比对。
4. 产出 `10-m2/F-03-fix-report.md`（diff + 前后数值表 + 残余风险）。

---

## 8. 变更记录

| 日期 | 版本 | 变更 |
|---|---|---|
| 2026-12-04 | v1 | 初版提案：待批准 |
