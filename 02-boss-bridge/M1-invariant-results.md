# M1 — 候选不变式 I1–I7 的测试化验证结果（02-boss-bridge）

> 里程碑：M1（威胁模型 → 不变式 → 可执行断言）
> 审查基线：`audit-baseline/07af2165/`（commit `07af21653ab3e8a8362bf5f63eb058047f562375`，solc 0.8.20）
> 工具链：Foundry `1.10.1`（官方 release，SHA256 已校验）
> 纪律：`src/` 全程只读未改；未读取 `audit-data/` 官方报告；结论独立产出

## 1. 测试方法与执行口径

双轨设计：

- `test_Ix_holds_*` —— 把不变式写成"**应当成立**"的正向断言。**跑红 = 证伪成功**，失败信息本身就是反例。
- `test_Ix_poc_*` —— 把违反态写成确定性复现（固定账户、固定金额、固定调用序列）。**跑绿 = 复现成立**，用于 M2 定级时可直接引用的证据。

这样做的原因：只留一个红灯说明不了"怎么破的"；只留一个 PoC 又说明不了"对应哪条不变式"。

```bash
forge test --match-test "_poc_"  -vv   # 期望全绿：12 passed
forge test --match-test "_holds" -vv   # 期望 6 红 1 绿：I6 是唯一成立的不变式
forge test -vv                          # 全量：31 passed / 6 failed / 37 total
```

## 2. 结果总表

| ID | 不变式 | 正向断言 | 证伪复现 | 违反序列（最小） | 根因 |
| --- | --- | --- | --- | --- | --- |
| **I1** | vault 余额 ≥ 未出金入金累计额 | ❌ RED<br>`vault 10e18 < ghost 20e18` | ✅ 2 条 | `depositTokensToL2(address(vault), attacker, 10e18)` | `L1BossBridge.sol:59-65`（无累计量；`:62` 丢弃返回值） |
| **I2** | 每笔 deposit 至多一次 L2 mint | ❌ RED<br>`deposits must be distinguishable on-chain` | ✅ 2 条 | 两笔同 `(from,to,amount)` 入金 → 日志逐字节相同 | `L1BossBridge.sol:37,65`（无 depositId/序号/已消耗标记） |
| **I3** | 出金签名绑定"用户+金额+一次性 nonce" | ❌ RED<br>`next call did not revert` | ✅ 2 条 | 同一 `(v,r,s)` 连调两次 `withdrawTokensToL1` | `L1BossBridge.sol:68-94`（message = `(target,value,data)`，无 chainId/nonce/deadline） |
| **I4** | `DEPOSIT_LIMIT` 约束累计入金 | ❌ RED<br>`200,000e18 > 100,000e18` | ✅ 1 条 | 存满 → 签名出金清零 → 再存满 | `L1BossBridge.sol:59`（判定 `balanceOf(vault)+amount`，非累计） |
| **I5** | 出金只能 `transferFrom(vault→收款人, amount)` | ❌ RED<br>`next call did not revert` | ✅ 3 条 | ① 签名执行 `token.approve(attacker,max)`<br>② `target=vault` → `approveTo(attacker,max)` 后搬空<br>③ `value>0` 打到任意地址 | `L1BossBridge.sol:88-90`（任意 `(target,value,data)` 原样 call） |
| **I6** | 只有 vault owner（bridge）可动 vault 资金 | ✅ **GREEN** | ✅ 1 条（代价量化） | 非 owner `approveTo` 回滚；EOA 无授权搬不动 | `L1Vault.sol:14-16`（onlyOwner）＋ `bridge:43`（无限额度） |
| **I7** | 入金 `from` 必须是真实出资方 | ❌ RED<br>`next call did not revert` | ✅ 1 条 | victim 只做过一次 `approve`，攻击者调 `depositTokensToL2(victim, attacker, 100e18)` | `L1BossBridge.sol:58-66`（`from` 由调用者任意指定） |

配套证据：`forge build` 的 lint 独立命中同一批位置 —— `arbitrary-send-erc20`、`erc20-unchecked-transfer`（`:62`）、`arbitrary-send-eth`、`reentrancy-eth`（`:90`）、`non-reentrant-not-first`（`:81`）、`unused-return`（`L1Vault:15`）。

## 3. 关键量化（可直接作为 M2 定级输入）

| 指标 | 值 | 来源用例 |
| --- | --- | --- |
| 单次调用制造的"无抵押铸币凭据" | 等于 `amount`，上限受 `DEPOSIT_LIMIT`（100,000e18）约束 | `I1_poc_depositFromVaultSelfTransfer` |
| false-return token 下的入金 | 抵押 0，事件照发，事件数 1 | `I1_poc_falseReturnTokenCreditsL2WithoutFunds` |
| 一份签名可换取的出金 | 2×amount（理论上可循环至 vault 见底） | `I3_poc_signatureReplayDrainsVaultTwice` |
| 签名体的字段数 | 3（`target,value,data`），长度 256 B，无第 4 字段位置 | `I3_poc_messageBindsNoNonceChainIdOrExpiry` |
| 累计入金 / 限额 | 2×（一次出金即可回收全部额度） | `I4_poc_limitIsInstantaneousBalance` |
| 一份签名可触达的 vault 比例 | 100%（bridge 对 vault 授权 `type(uint256).max`） | `I6_poc_infiniteAllowanceMakesVaultAllOrNothing` |
| 攻击者成本（I7） | 0（只消耗受害者额度） | `I7_poc_thirdPartySpendsVictimAllowance` |

## 4. 可达性边界（M2 定级必须区分，本轮只标注不下结论）

| ID | 前置条件 | 可达性 |
| --- | --- | --- |
| I1 / I7 | 无（任意 EOA 可调；I7 仅需受害者做过一次 `approve`） | **高**：无需特权、无需签名 |
| I4 | 无（需要一笔正常出金发生，用以回收额度） | **高**：正常运营即可满足 |
| I3 | 攻击者持有**任意一份**自己的出金签名 | **高**：用户本人就能拿到自己那笔签名 |
| I5 / I6-poc | 需要 operator 对越界 message 签名 | **中→高**：正常运营不会签；价值在于"签名体系出事时，损失从单笔提款放大为任意调用/金库全额" |
| I2 | 链上不可表达，定级取决于链下监听器去重实现 | **取决于仓库外组件**，链上侧无法单独定级 |

## 5. 产物清单

| 文件 | 说明 |
| --- | --- |
| `test/base/BridgeFixture.t.sol` | 共享夹具 + `Deposit` 日志过滤器（入金交易会同时产生 `Transfer` 与 `Deposit`） |
| `test/base/GhostLedger.t.sol` | 链下镜像记账（累计入金/出金），I1/I4 的判定底座 |
| `test/base/Tokens.sol` | `FalseReturnToken` |
| `test/baseline/{L1TokenBridge,TokenFactoryTest}.t.sol` | 上游 18 个用例移植，绿灯基线 |
| `test/I1..I7_*.t.sol` | 7 个不变式文件，共 19 个用例 |
| `run-logs/C18-baseline-ported.log` | 基线绿灯 |
| `run-logs/C23-holds-track.log` | 正向轨 6 红 1 绿 |
| `run-logs/C24-full-suite.log` | 全量 31/37 |

## 6. 过程中修掉的 5 处测试侧缺陷（不涉及合约）

1. `view` 修饰符加到 `assertEq/assertTrue` 所在函数 → solc `Error 8961`（assert 会写日志，非 view）。
2. I1 自转账路径在 vault 余额为 0 时被 OZ 余额检查挡住 → 先建立真实底仓。
3. 日志计数按总条数断言 → 入金一次产生 `Transfer` + `Deposit` 两条，改为按事件签名过滤。
4. `abi.encode` 长度公式漏算 `bytes` 长度字（256 vs 224）。
5. 同上，I7 日志计数与解码错位。

## 7. 下一步（M2）

1. 为 I1 / I3 / I4 三条高可达路径写**端到端资金损失链**：入金 → 铸币凭据 → 出金 → 资金落袋，估算最大损失（受 `DEPOSIT_LIMIT` 与 vault 实际余额约束）。
2. I2 需要把"链下去重"作为显式假设建模，否则只能标注为"依赖外部组件"。
3. 提交前复核：所有结论只对 `07af2165` 生效；本地 HEAD（`d59479c`）已用 `SafeERC20` 修掉 I1 的 false-return 分支，需在报告中明确区分版本。
