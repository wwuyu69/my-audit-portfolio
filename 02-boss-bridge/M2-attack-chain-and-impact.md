# M2 — 端到端攻击链与影响评估（02-boss-bridge）

> 审查者：wuka (独立安全研究员)
> 基线：固定 commit 快照 `src/`（`07af21653ab3e8a8362bf5f63eb058047f562375`，solc 0.8.20）
> 工具链：Foundry 1.10.1；`src/` 全程只读；未查阅 `audit-data/` 官方报告
> 全部 PoC 通过：`forge test --match-path "test/M2_*"` → **4 passed**

## 1. 结论摘要

攻击者**无任何特权、无任何初始资金、不掌握 operator 私钥**，可以把 vault 清空，并把链下 L2 的铸币额度抬到任意高。

| 影响项 | 数值 | 依据 |
| --- | --- | --- |
| 攻击者初始资本 | **0 BBT** | `test_M2_poc_zeroCapitalDrainsVault` 断言 `balanceOf(attacker) == 0` |
| 单次调用可制造的铸币凭据 | `min(B, LIMIT − B)`，最大 **50,000 BBT**（B = LIMIT/2） | OZ 余额检查 + `:59` 限额检查 |
| 调用次数上限 | **无**（同一份额度余量可无限复用） | `test_M2_poc_creditGrowsUnboundedAtConstantCollateral`（100 轮，抵押零变动） |
| L1 vault 最大损失 | **= vault 当刻余额 ≤ `DEPOSIT_LIMIT` = 100,000 BBT** | 攻击者凭据恒 ≥ vault 余额 |
| L2 增发上限 | **无上界**（由链下服务行为决定，仓库外） | 每笔 `Deposit` 事件对应一次 mint |
| 一份 I3 签名的提款次数 | `floor(vaultBalance / amount)`，10 BBT 签名可提 **10,000** 次 | `test_M2_poc_singleSignatureDrainsToLastWei` |

## 2. 攻击链：I7 → I1 → I4 → 出金

测试：`test/M2_end_to_end_attack.t.sol::test_M2_poc_zeroCapitalDrainsVault`

```
起始：诚实用户已锁 40,000 BBT；受害者余额 1,000 BBT 且已 approve(bridge)；攻击者 0 BBT

① I7   attacker → depositTokensToL2(victim, attacker, 1,000)
       vault 40,000 → 41,000；victim 1,000 → 0；攻击者获得 1,000 的 L2 铸币凭据
       攻击者支出：0

② I1   attacker → depositTokensToL2(address(vault), attacker, 41,000)
       transferFrom(vault, vault, 41,000) 是空转：vault 余额仍 41,000
       但 emit Deposit(vault, attacker, 41,000) → 链下记账 +41,000
       攻击者支出：0

③ I4   重复 ②（每轮 41,000，因为余额没变、限额余量也没变）
       3 轮后攻击者凭据 = 1,000 + 3 × 41,000 = 124,000 > DEPOSIT_LIMIT
       攻击者支出：0

④ 出金 链下 operator 依据 Deposit 事件认为攻击者有 124,000 可用
       签一笔 41,000 的提款 → attacker.withdrawTokensToL1(attacker, 41,000)
       vault 41,000 → 0；attacker 41,000

终态：vault 0 / attacker 41,000 / user 0 / victim 0
```

链下签字这一步**不引入额外漏洞**：README 明示链下服务依据 `Deposit` 事件做 mint 与出金审批。测试里的 `_naiveOffChainSigner()` 只是把这一行为显式化 —— 它的全部输入就是链上事件。

## 3. 损失模型

设 vault 余额 `B`、`LIMIT = 100,000e18`。

1. **单次空转上限**：`perCall = min(B, LIMIT − B)`。
   - 下界来自 OZ `_update` 的余额检查（vault 至少有 amount）：若按 `LIMIT − B` 取值，转账会直接触发 `ERC20InsufficientBalance`，因此单次上限被压缩为 `min(B, LIMIT − B)`。
   - 上界来自 `:59` 的限额检查。
   - 峰值在 `B = LIMIT/2 = 50,000 BBT` 处取得。
2. **凭据无上界**：`credit(N) = N × perCall`，与抵押完全解耦 → **L2 供应量可被任意抬升**。
3. **L1 可提上限**：`min(credit, B)`；因 `credit` 可任意大，**L1 损失 = B**，其绝对值被 `DEPOSIT_LIMIT` 封顶在 **100,000 BBT**。
4. **I7 的独立贡献**：把"受害者的 L1 余额"转换进 vault，同时把铸币凭据记到攻击者名下。单个受害者损失 = 其对 bridge 的剩余授权额，可批量针对所有做过 approve 的用户。

> 关键点：`DEPOSIT_LIMIT` 在这里不是风险上限，而是**攻击者一次能榨取的抵押上限**。真正没有上限的是 L2 侧增发与"调用次数"。

## 4. I3 天花板

测试：`test/M2_I3_replay_ceiling.t.sol`

| 项 | 结论 |
| --- | --- |
| 签名字段 | `(target, value, data)` 共 3 个，长度 256 B，无 chainId / nonce / deadline / verifying contract |
| 重放次数 | `floor(vaultBalance / amount)`，与签名本身状态无关 |
| 实测 | vault 100 BBT、签名额 10 BBT → 同一份 `(v,r,s)` 连续成功 10 次，vault 归零 |
| 规模化 | vault 满载 100,000 BBT、签名额 10 BBT → **10,000 次**；签名额 1 wei → 理论上无实用上限（受 gas 与区块限制） |
| 停止条件 | 仅"余额不足"，不是"签名已用"（`test_M2_poc_replayStopsOnlyAtInsufficientLiquidity`） |
| 跨合约复用 | 消息不绑定 `address(this)`，同一签名在任意第二个部署上同样通过校验 |

## 5. Severity 建议

| ID | 建议定级 | 理由 | 可达性 |
| --- | --- | --- | --- |
| **I1**（`from = vault` 自转账 + 丢弃 `transferFrom` 返回值） | **Critical** | 零资本、零特权即可无限制造铸币凭据；返回 false 的 token 下更是"链上零变动 + 事件照发" | 无前置条件 |
| **I3**（签名无 nonce / 无域绑定） | **Critical** | 任一份有效签名即可清空 vault，次数仅受流动性限制；且跨合约复用 | 攻击者/用户自己就能拿到自己那笔签名 |
| **I7**（`from` 无绑定 + `l2Recipient` 与资金方解耦） | **High** | 无特权盗用他人授权额度，受害者 L1 余额直接损失，攻击者零成本 | 受害者需做过一次 approve（常见钱包 UX） |
| **I4**（限额判瞬时余额） | **Medium**（单独）／**Critical**（作为放大器） | 单独只是防护被绕过；与 I1 组合后使"次数"完全不受约束 | 无前置条件 |
| **I5**（`sendToL1` 任意 `(target,value,data)`） | **High** | 正常运营不会签越界消息，故不是独立入口；但签名体系一旦出问题，损失从"单笔提款"放大到"任意调用 + vault 全额" | 需 operator 签名 |
| **I2**（无 depositId / 去重结构） | **Medium（待定）** | 链上不可表达，定级完全取决于链下监听器的去重实现，无法在链上单独定级 | 取决于仓库外组件 |
| **I6**（vault 权限集中于 bridge + 无限额度） | **Informational** | 不变式成立；README 已自认中心化风险，但它使 I1/I3/I5 的代价从"部分损失"变为"全额损失" | — |

### 版本区分（写报告时必须保留）

本地 `HEAD d59479c` 用 `SafeERC20.safeTransferFrom` 修掉了 I1 的 **false-return 分支**，但**没有**修：`from` 无绑定（I7）、自转账空转（I1）、限额按余额判定（I4）、签名无 nonce（I3）、任意 call（I5）。因此"升级到 HEAD 即安全"不成立。

## 6. 修复建议（按优先级）

1. **I1/I7**：`depositTokensToL2` 只允许 `from == msg.sender`（或引入 EIP-712 的显式授权票据）；`permit` 式授权与入金分离。
2. **I1**：`transferFrom` 改为 `safeTransferFrom`；同时禁止 `from == address(vault)`，并校验实际到账额（`balanceBefore/After` 差值）。
3. **I3**：签名改 EIP-712，包含 `chainId + verifyingContract + nonce + deadline + user + amount`；链上维护 `usedNonce` 或单调序号。
4. **I4**：引入 `totalDeposited` 累计量，限额判累计而非余额；或改"每用户/每 epoch 配额"。
5. **I5**：把出金执行面收紧为 `token.safeTransferFrom(vault, to, amount)`，删除通用 `call`（含 `value`）。
6. **I2**：事件增加单调 `depositId`，链上记录"已消费"位图，供链下做幂等。

## 7. 证据与假设

| 项 | 内容 |
| --- | --- |
| PoC | `test/M2_end_to_end_attack.t.sol`（3 项）、`test/M2_I3_replay_ceiling.t.sol`（2 项），全部 PASS |
| 复现 | `forge test --match-path "test/M2_*" -vv` → 4 passed |
| 全量 | 41 tests：35 passed / 6 failed —— 6 个 failed 全是 M1 的 `_holds` 正向断言（按设计跑红） |
| 假设 1 | 链下服务依据 `Deposit` 事件记账并据此签发提款（README 明示） |
| 假设 2 | L2 侧合约未交付，属 out-of-scope；"L2 无限增发"的美元损失无法在本仓库量化，只能给链上可观测上界 |
| 假设 3 | 攻击者不掌握 owner / operator 私钥，不改链下服务 |
| 局限 | 未做 fork 主网测试（项目无部署实例）；金额单位为 BBT（18 位小数），未折算法币 |
