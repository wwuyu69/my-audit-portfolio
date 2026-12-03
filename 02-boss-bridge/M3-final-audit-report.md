# L1BossBridge 安全审计报告

**审查者**：wuka (独立安全研究员)
**目标**：Boss Bridge — L1 侧跨链桥（`L1BossBridge` / `L1Vault` / `L1Token` / `TokenFactory`）
**基线**：commit `07af21653ab3e8a8362bf5f63eb058047f562375`，solc `0.8.20`
**工具链**：Foundry `1.10.1`（官方 release，SHA256 校验通过）
**规模**：4 个在范围文件，约 4.8 KB
**方法**：威胁建模 → 候选不变式 → 双轨可执行断言 → 组合攻击链 → 修复与回归验证
**结论**：**5 条高危路径，其中 2 条 Critical**。攻击者在**零资本、零特权**条件下可清空金库并无限抬高 L2 铸币额度。

> 独立性声明：全过程未查阅上游官方审计报告（`audit-data/`），结论独立产出。
> 所有结论仅对上述 commit 生效。本地 `HEAD d59479c` 的差异见 §9。

---

## 1. 摘要

| ID | 问题 | 定级 | 可达性 |
| --- | --- | --- | --- |
| **H-01** | 入金 `from` 无调用者绑定，`l2Recipient` 与出资方解耦（I7） | **High** | 无前置（受害者需 approve 过一次） |
| **H-02** | `from = vault` 自转账可空转铸币凭据；`transferFrom` 返回值被丢弃（I1） | **Critical** | 无前置 |
| **H-03** | 出金签名无 nonce / deadline / chainId / verifyingContract（I3） | **Critical** | 持有任一份有效签名 |
| **M-01** | `DEPOSIT_LIMIT` 判瞬时余额而非累计入金（I4） | Medium（单独）/ Critical（与 H-02 组合） | 无前置 |
| **M-02** | `sendToL1` 接受任意 `(target, value, data)` 并原样 `call`（I5） | **High** | 需 operator 签名；放大器 |
| **L-01** | `Deposit` 事件无 `depositId`，链上无法去重（I2） | Low–Medium（依赖链下实现） | 取决于仓库外组件 |
| **I-01** | vault 权限集中于 bridge，且 bridge 持 `type(uint256).max` 额度（I6） | Informational | 已知中心化风险 |

**一句话结论**：`DEPOSIT_LIMIT` 不是风险上限，而是攻击者一次能榨取的抵押上限；真正没有上限的是"调用次数"与"L2 增发量"。

---

## 2. 范围与方法

### 2.1 范围

| 文件 | blob | 角色 |
| --- | --- | --- |
| `src/L1BossBridge.sol` | `ae9e6dfd` | 入金、出金、签名校验、暂停、signer 管理 |
| `src/L1Vault.sol` | `e9239224` | 持币 + 对 bridge 的无限授权 |
| `src/L1Token.sol` | `b54a6cfc` | 被桥接的 ERC20 |
| `src/TokenFactory.sol` | `396bec39` | token 副本部署工厂 |

范围外：L2 侧合约（未交付）、非 `L1Token` 系 ERC20 的 weird 行为、链下监听器/签名服务、README 已自认的已知问题。

### 2.2 基线漂移（必须先修正的问题）

本地工作区 `src/` 并非审计承诺的 commit：

| 项 | `07af2165` | 本地 HEAD `d59479c` |
| --- | --- | --- |
| 入金转账 | `token.transferFrom(...)`（返回值丢弃） | `SafeERC20.safeTransferFrom` |
| 修饰符顺序 | `whenNotPaused nonReentrant` | `nonReentrant whenNotPaused` |

因此本次审计把固定 commit 的 4 个文件落到 `src/`（固定 commit 快照）并锁定为唯一结论对象。**直接审上游工作副本会漏掉 H-02 的 false-return 分支。**

### 2.3 威胁模型

攻击者 = 普通以太坊用户：无 owner/operator 私钥，不改链下服务，可任意调用 external/public 函数，可观察全部事件与 calldata，可重放自己获得的签名，可部署辅助合约。

四个信任断点：用户→bridge 入金入口、事件→链下 mint 的事实传递、签名→出金执行、owner→角色配置。

---

## 3. 候选不变式与验证结果

双轨设计：`test_Ix_holds_*` 写"应当成立"的正向断言（**跑红 = 证伪成功**）；`test_Ix_poc_*` 写违反态的确定性复现（**跑绿 = 复现成立**）。

| ID | 不变式 | 正向断言 | 证伪复现 | 结论 |
| --- | --- | --- | --- | --- |
| I1 | vault 余额 ≥ 未出金入金累计额 | ❌ `vault 10e18 < ghost 20e18` | ✅ 2 条 | 不成立 |
| I2 | 每笔 deposit 至多一次 L2 mint | ❌ 链上不可区分 | ✅ 2 条 | 链上不可表达 |
| I3 | 签名绑定用户+金额+一次性 nonce | ❌ 未回滚 | ✅ 2 条 | 不成立 |
| I4 | `DEPOSIT_LIMIT` 约束累计入金 | ❌ `200,000e18 > 100,000e18` | ✅ 1 条 | 不成立 |
| I5 | 仅允许 `transferFrom(vault→收款人, amount)` | ❌ 未回滚 | ✅ 3 条 | 不成立 |
| I6 | 只有 vault owner（bridge）可动 vault 资金 | ✅ | ✅ 1 条（代价） | **成立** |
| I7 | 入金 `from` 必须是真实出资方 | ❌ 未回滚 | ✅ 1 条 | 不成立 |

`forge build` 的 lint 独立命中同一批位置：`arbitrary-send-erc20`、`erc20-unchecked-transfer`（`:62`）、`arbitrary-send-eth`、`reentrancy-eth`（`:90`）、`non-reentrant-not-first`（`:81`）、`unused-return`（`L1Vault:15`）。

---

## 4. 组合攻击链：零资本清空金库

`test/M2_end_to_end_attack.t.sol::test_M2_poc_zeroCapitalDrainsVault`

```
起始：诚实用户锁入 40,000 BBT；受害者 1,000 BBT 且已 approve(bridge)；攻击者 0 BBT

① H-01  depositTokensToL2(victim, attacker, 1,000)      vault 41,000 / 攻击者凭据 1,000 / 支出 0
② H-02  depositTokensToL2(address(vault), attacker, 41,000)
        transferFrom(vault, vault, ·) 空转 → vault 仍 41,000，但 emit Deposit → 凭据 42,000
③ M-01  重复 ② ×2（余额没变 ⇒ 额度余量没变）            → 凭据 124,000 > DEPOSIT_LIMIT
④ 出金  链下按事件记账，签 41,000 → attacker 收款       vault 0 / attacker 41,000

终态：vault 0、user 0、victim 0、attacker 41,000。攻击者净投入 0。
```

链下签字不引入额外漏洞：README 明示链下服务依据 `Deposit` 事件执行 mint 与出金审批，测试中的 `_naiveOffChainSigner()` 只是把这一行为显式化。

### 4.1 损失模型

设 vault 余额 `B`、`LIMIT = 100,000e18`：

| 量 | 公式 | 值 |
| --- | --- | --- |
| 单次空转上限 | `min(B, LIMIT − B)` | 峰值 `LIMIT/2 = 50,000 BBT`（`B = LIMIT/2`） |
| 凭据总量 | `N × min(B, LIMIT − B)`，`N` 无上限 | 无界 |
| L1 可提上限 | `min(credit, B)` → `credit` 无界 ⇒ `= B` | **≤ 100,000 BBT** |
| L2 增发 | 每笔 `Deposit` 一次 mint | 无界（仓库外，无法在链上定级） |

**注意**：自转账需要 vault 余额 ≥ amount（OZ `_update` 的余额检查），这正是单次上限取 `min(B, LIMIT − B)` 的原因。该约束只限制**单次**金额，不限制**次数**。

### 4.2 签名重放天花板（H-03）

`test/M2_I3_replay_ceiling.t.sol`

| 项 | 结论 |
| --- | --- |
| 签名字段 | `(target, value, data)`，共 3 个，无 nonce/deadline/chainId/verifyingContract |
| 重放次数 | `floor(vaultBalance / amount)`，与签名状态无关 |
| 实测 | vault 100 BBT、签名额 10 BBT → 同一 `(v,r,s)` 连续成功 10 次，vault 归零 |
| 规模化 | vault 满载 100,000 BBT、签名额 10 BBT → **10,000 次** |
| 停止条件 | 仅"余额不足"，不是"签名已用" |
| 跨合约 | 消息不绑定 `address(this)`，同一签名在第二个部署上同样通过校验 |

---

## 5. I2：链下防重放建模

链上补 `depositId` 之后（见 §6），链下必须具备幂等键，否则链上补了也白补。

### 5.1 幂等键设计

**唯一键 `(chainId, bridge_address, depositId)`** —— 不能用 `(from, to, amount)`：
- 同一用户对同一收款人、同一金额的多次入金在 `(from,to,amount)` 下完全重合；
- 跨部署/跨链的同参数入金也会重合，导致错误去重或错误增发。

### 5.2 监听器伪代码

```python
# on Deposit(depositId, from, to, amount) emitted by BRIDGE on CHAIN_ID
def handle_deposit(log):
    key = f"{CHAIN_ID}:{BRIDGE_ADDR}:{log.depositId}"

    # 1) 等最终性，避免 reorg 后重复 mint
    receipt = rpc.get_transaction_receipt(log.tx_hash)
    if not is_finalized(receipt):
        return REQUEUE_LATER

    # 2) 原子占位：SETNX 保证同一 id 只有一个 worker 进入
    if not redis.set(key, "PENDING", nx=True, ex=3600):
        return ALREADY_HANDLED

    try:
        # 3) 链上只认事件口径：金额以事件为准，不重新推算
        tx = mint_on_l2(to=log.to, amount=log.amount, ref=key)
        redis.set(key, f"MINTED:{tx.hash}", ex=None)
        persist(key, tx.hash, log.block_number)
    except Exception:
        redis.delete(key)          # 失败释放占位，允许重试
        raise
```

### 5.3 历史回扫与对账

```python
# 冷启动/回扫：按 blockNumber 升序, 逐块处理, 幂等键天然去重
for bn in range(start_block, latest_block + 1):
    for log in rpc.get_logs(BRIDGE_ADDR, "Deposit", bn):
        handle_deposit(log)        # 重复执行安全

# 对账：链上 depositId 集合 vs 已 mint 的 ref 集合
missing = onchain_ids - minted_refs
extra   = minted_refs - onchain_ids
alert_if(missing or extra)
```

### 5.4 关键约束

1. **必须先有链上唯一标识**：基线事件只有 `(from,to,amount)`，链下只能退化为 `(tx_hash, log_index)` 去重 —— 对 reorg 与多实例部署极其脆弱。
2. **mint 与"已处理"标记必须原子**（同一 DB 事务或 outbox 模式），否则崩溃窗口内会双花。
3. **不要信任链下自建的序号**：仅以链上 `depositId` 为准，链下只能记录"是否已消费"。

---

## 6. 修复方案与验证（M3）

修复代码位于 `src_fixed/`，原始 `src/` 保持只读未改一个字节。

### 6.1 改动清单

| 不变式 | 修复手段 | 代码位置 |
| --- | --- | --- |
| I7 | `if (from != msg.sender) revert CallerNotDepositor()` | `L1BossBridgeFixed.sol:86` |
| I1 | `SafeERC20.safeTransferFrom` + `balanceAfter − balanceBefore == amount` 到账校验；自转账因"vault 不可能发起调用"被结构性消除 | `:95-98` |
| I4 | 先判后转：`amount > DEPOSIT_LIMIT − totalDeposited` → revert；`totalDeposited` 单调累加；`DEPOSIT_LIMIT` 改 `immutable` | `:91-102` |
| I3 | EIP-712 `Withdrawal(address to,uint256 amount,uint256 nonce,uint256 deadline)` + `usedNonce` 位图 + 域绑定（chainId/verifyingContract）+ deadline | `:109-139`（`usedNonce` 落位 `:130`） |
| I5 | 删除 `sendToL1`；唯一出金动作是 `vault.transferOut(to, amount)` | `:133` |
| I6 | `L1VaultFixed` 用 `transferOut`（onlyOwner）取代 `approveTo`；bridge 不再持有无限额度 | `L1VaultFixed.sol:28-30` |
| I2 | `Deposit(uint256 indexed depositId, from, to, amount)`，`depositCount` 单调 | `:54, :102-103` |

### 6.2 攻击 → 拦截对照（`test/M3_fixed_defense.t.sol`，11/11 PASS）

| 原攻击 | 基线结果 | 修复后结果 | 拦截错误 |
| --- | --- | --- | --- |
| H-01 第三方消费 victim 额度 | 成功，victim 归零 | 拦截 | `CallerNotDepositor` |
| H-02 `from = vault` 空转 | 成功，凭空铸币 | 拦截 | `CallerNotDepositor` |
| H-02 false-return token | 成功，零抵押铸币 | 拦截 | `SafeERC20FailedOperation` |
| M-01 出金后重新存满限额 | 成功，累计 2×LIMIT | 拦截 | `DepositLimitReached` |
| H-03 同一签名重放 | 成功，vault 清空 | 拦截 | `NonceAlreadyUsed` |
| H-03 过期签名 | 无此概念 | 拦截 | `Expired` |
| H-03 跨合约复用签名 | 通过 | 拦截 | `Unauthorized` |
| M-02 任意 `(target,value,data)` | 成功，可掏空 vault | 入口不存在 | call 返回 `false` |
| M-02 `vault.approveTo` | 成功 | 入口不存在 | call 返回 `false` |
| I-01 无限额度 | `allowance = uint256.max` | `allowance = 0` | 断言通过 |
| L-01 事件无 id | topics 长度 1 | topics 长度 4，id 单调 | 断言通过 |

**功能回归**：`test_M3_legitDepositAndWithdrawalStillWork` 证明正常入金/出金/EIP-712 签名/`nonce` 消费全部工作 —— 修复不是靠"把功能打死"换来的。

### 6.3 修复版仍需注意

1. `DEPOSIT_LIMIT` 为 immutable，运行期无法调整；若需治理调参，应改为带 timelock 的可变参数。
2. `usedNonce` 位图不回收，nonce 空间为 `uint256`，实际无耗尽风险，但链下必须单调分配。
3. 出金仍未限制"单笔/单日上限"，签名密钥泄露时的损失上限仍是 vault 全额 —— 建议叠加熔断阈值。
4. 中心化风险未消除（owner 可 `setSigner`、可 pause），属设计取舍，需配合多签 + timelock。

---

## 7. 复现

```bash
# 环境：Foundry 1.10.1，solc 0.8.20（forge 自动拉取）
forge build

# M1：不变式双轨
forge test --match-test "_poc_"  -vv     # 12 passed（证伪复现）
forge test --match-test "_holds" -vv     # 6 failed / 1 passed（正向断言，红即证伪）

# M2：端到端攻击链
forge test --match-path "test/M2_*" -vv  # 4 passed

# M3：修复验证
forge test --match-path "test/M3_*" -vv  # 11 passed

# 全量
forge test -vv                            # 52 tests：46 passed / 6 failed（红为设计性）
```

---

## 8. 假设与局限

1. **链下行为假设**：链下服务依据 `Deposit` 事件记账并签发提款（README 明示的设计）。
2. **L2 未交付**：L2 合约属 out-of-scope，"无限增发"的法币损失无法在本仓库量化，只能给出链上可观测上界。
3. **未做 fork 主网测试**：项目无部署实例（README 表述为 "We plan on launching"）。
4. **金额单位**：BBT（18 位小数），未折算法币。
5. **weird-ERC20**：README 将其列为范围外；本次仅把"返回 false 的 token"作为 I1 分支的测试替身使用，不据此单独评级。

---

## 9. 版本区分（重要）

本地 `HEAD d59479c` 引入 `SafeERC20.safeTransferFrom`，**只**修掉了 H-02 的 false-return 分支。以下问题在 HEAD 上**全部仍然存在**：

- `from` 无调用者绑定（H-01）
- `from = vault` 自转账空转（H-02 主路径）
- 限额判瞬时余额（M-01）
- 签名无 nonce/deadline/域绑定（H-03）
- `sendToL1` 任意 call（M-02）

**"升级到 HEAD 即安全"不成立。**

---

## 10. 附录：产物清单

| 路径 | 说明 |
| --- | --- |
| `src/`（只读） | 审计基线 4 文件 |
| `src_fixed/` | `L1BossBridgeFixed.sol`、`L1VaultFixed.sol` |
| `test/base/` | 夹具、ghost 记账、`FalseReturnToken` |
| `test/baseline/` | 上游 18 用例移植（绿灯基线） |
| `test/I1..I7_*.t.sol` | M1 七条不变式，19 用例 |
| `test/M2_*.t.sol` | 端到端攻击链、I3 天花板，4 用例 |
| `test/M3_fixed_defense.t.sol` | 修复验证，11 用例 |
| 测试 | `forge test -vv` → 46 passed / 6 failed / 52 total（6 红为 `_holds` 轨设计性结果） |
| `M0-scope-and-threat-model.md` | 授权边界与范围收敛 |
| `M1-invariant-results.md` | 不变式验证明细 |
| `M2-attack-chain-and-impact.md` | 攻击链与定级过程 |
