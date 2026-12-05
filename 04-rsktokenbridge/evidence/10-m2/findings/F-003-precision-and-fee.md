# F-003 精度换算与手续费取整导致的价值侵蚀

| 字段 | 内容 |
| --- | --- |
| 编号 | F-003 |
| 关联攻击面 | S5（精度、取整与费率的会计一致性） |
| 严重度 | 高（子项 A：本金可被静默全额收取）；中（子项 B：记账余数被丢弃） |
| 置信度 | 确认（本地链双轨复现） |
| 位置 | `Bridge.sol:596-600`（取整并入手续费）、`:499`（整除截断） |
| 基线 | `29f0ac0f93a9bb49e90d7cebae614e1236864fec` |
| 状态 | 已复现；补丁已产出并回归 |

## 1. 子项 A：取整余数并入手续费，最小单位归链被 100% 抽走

### 1.1 逻辑

`crossTokens` 在侧链代币（回铸）分支中，把「净额对 granularity 的余数」整体并入手续费：

```solidity
// Bridge.sol:594-600（基线）
uint256 granularity = LibUtils.getGranularity(tokenToUse);
uint256 modulo = amountMinusFees.mod(granularity);
fee = fee.add(modulo);
amountMinusFees = amountMinusFees.sub(modulo);
IERC777(tokenToUse).burn(amountMinusFees, userData);
```

当 `amountMinusFees < granularity` 时，`modulo == amountMinusFees`，于是 `amountMinusFees` 归零、`fee` 吞下全部本金：交易不报错、`Cross` 事件金额为 0，用户资产无声消失。

`setFeePercentage` 的上限是 `feePercentageDivider/10`（10%，`Bridge.sol:652`），但上述路径使**实际抽成可达 100%**，与费率上限的语义直接冲突。

### 1.2 攻击/损失路径

1. 用户把精度为 8 的代币（granularity `1e10`）从远端链桥回本链，金额恰好为 1 个最小可表示单位；
2. 名义费率 2.5%，`fee = 1e10 × 250 / 10000 = 2.5e8`，净额 `9.75e9`；
3. 余数 `9.75e9` 被并入手续费 ⇒ `fee = 1e10`、净额 `0`；
4. 桥不铸造、不释放任何资产，手续费地址独得全额。

该路径无需攻击者身份：只要用户选择小额归链（或某代币最小单位恰好落在该区间），就会自然触发。对 6 位精度代币（granularity `1e12`）同样成立。

### 1.3 双轨证据

`test/_poc_/P05_fee_rounding_dust.js`（名义费率 2.5%、granularity `1e10`）：

| 观测 | 基线 | 修复态 |
| --- | --- | --- |
| 铸造到账 | `1e10` | `1e10` |
| 归链金额 | `1e10` | `1e10` |
| `Cross._amount` | **0** | 交易回滚 |
| 进入手续费 | **`1e10`（100%）** | 0 |
| 用户剩余 | **0** | `1e10`（资产保留） |
| 回滚信息 | — | `Bridge: net amount below granularity` |

`test/_holds_/I5_fee_accounting.js`：

| 用例 | 基线 | 修复态 |
| --- | --- | --- |
| H1 常规金额（`1e12`）抽成 ≤ 名义 + 1 个精度单位 | 实收 `3e10` vs 名义 `2.5e10`，容差内，通过 | 通过 |
| H2 最小单位实际抽成比例 | 100%（断言成立即缺陷存在） | 交易被拒、资产不受损（断言翻转） |

> 补充：即便在通过 H1 的常规金额下，实收也高于名义值（3% vs 2.5%），说明取整方向始终对协议有利、对用户不利，属同一根因的不同表现。

## 2. 子项 B：出金整除截断，记账余数被静默丢弃

### 2.1 逻辑

```solidity
// Bridge.sol:497-501（基线）
uint256 decimals = LibUtils.getDecimals(_originalTokenAddress);
uint256 formattedAmount = _amount.div(uint256(10) ** (18 - decimals));
require(_fee <= formattedAmount, "Bridge: fee too high");
```

`_amount` 以 18 位归一，除以 `10^(18-decimals)` 时**向下取整**，余数直接丢弃；`claimed[hash]` 仍被置真（`Bridge.sol:405`），交易无法重试。

### 2.2 双轨证据

`test/_poc_/P06_claim_truncation.js`（8 位精度代币、换算除数 `1e10`）：

| 观测 | 基线 | 修复态 |
| --- | --- | --- |
| 记账值 | `10000000007` | `10000000007` |
| 实收 | **1**（应为 1 个最小单位） | 回滚 |
| 丢弃余数 | **7** | — |
| `claimed` 状态 | 置真，无法重领 | 未置真 |
| 回滚信息 | — | `Bridge: amount below token precision` |

### 2.3 定级说明

子项 B 单次损失为 dust 级（上限 `10^(18-decimals)-1` 个归一单位），但性质是「静默丢币 + 不可重试」。按默认拒绝口径定为中。

## 3. 修复

文件：`src_fixed/merged/Bridge.sol`（独立补丁 `src_fixed/F-003.patch`）

| 位置 | 修改 | 理由 |
| --- | --- | --- |
| `crossTokens` 回铸分支 | 取整后新增 `require(amountMinusFees >= granularity, "Bridge: net amount below granularity")` | 净额不足一个精度单位时拒绝整笔归链，用户资产留在原账户 |
| `_claimCrossBackToToken` | 新增 `require(_amount.mod(uint256(10) ** (18 - decimals)) == 0, "Bridge: amount below token precision")` | 记账值必须对齐代币精度，避免截断吞币并置真 `claimed` |

两者均只增加前置校验，不改变正常金额下的行为（H1 对照组在修复前后均通过）。

## 4. 复现命令

```powershell
$d = 'E:\node-v16.20.2-win-x64\node-v16.20.2-win-x64'
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
$env:PATH = "$d;$env:PATH"
Set-Location "$root\_audit_cache\hh"
& "$d\node.exe" -r ".\scripts\polyfill.js" ".\node_modules\hardhat\internal\cli\cli.js" test `
  "$root\test\_poc_\P05_fee_rounding_dust.js" `
  "$root\test\_poc_\P06_claim_truncation.js" `
  "$root\test\_holds_\I5_fee_accounting.js" --config hardhat.config.js
```

## 5. 残余风险

1. 修复后，小额归链会直接被拒（而非按比例收费）。若业务希望支持粉尘级归链，需要另行设计「费用向下取整 + 余数留存在桥上」的记账方案，并明确定义余数归属。
2. `LibUtils.getDecimals` 对返回值做 `uint8` 强转（`LibUtils.sol:19`），异常返回的代币可能被按错误精度换算；本项依赖白名单准入控制，未单独计为发现。
3. `decimals > 18` 的代币会在 `18 - decimals` 处下溢回滚，该类代币的入金与出金整笔不可用；属白名单准入约束，建议在准入检查中显式拒绝。

---

审计员 · 2026-12-05
