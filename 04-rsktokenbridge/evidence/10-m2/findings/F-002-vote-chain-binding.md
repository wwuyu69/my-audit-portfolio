# F-002 验证者投票未绑定链上下文（旧票跨链复用 + 记账不可逆顶替）

| 字段 | 内容 |
| --- | --- |
| 编号 | F-002 |
| 关联攻击面 | S1（跨链消息伪造/重放）、S2（验证者合谋与密钥） |
| 严重度 | 高（按默认拒绝口径：授权凭证未显式绑定链上下文，即视为越权） |
| 置信度 | 确认（本地链双轨复现，含存储层旧票还原） |
| 位置 | `bridge/contracts/Federation/Federation.sol:108-125`（计票）、`:135-137`（去重）、`Bridge.sol:193`（一次性绑定） |
| 基线 | `29f0ac0f93a9bb49e90d7cebae614e1236864fec` |
| 状态 | 已复现；补丁已产出并回归 |

## 1. 子项 A：无链 ID 的旧票可跨链上下文复用（阈值绕过）

### 1.1 逻辑

`Federation.validateTransaction` 同时统计两套键：

```solidity
// Federation.sol:108-125（基线）
for (uint256 i = 0; i < members.length; i++) {
  if (votes[transactionIdMultichain][members[i]]) {
    amountVotes += 1;
  } else if (votes[transactionId][members[i]]) {   // ← 旧键：7 字段，不含 originChainId / destinationChainId
    amountVotes += 1;
  }
  if (amountVotes >= minimumVotes && amountVotes >= required) return true;
}
```

- `transactionId`（旧键）= `keccak256(token, sender, receiver, amount, blockHash, txHash, logIndex)`，来自 `FederationV2.getTransactionId`，**不含任何链 ID**。
- `transactionIdMultichain`（新键）= 上者追加 `originChainId`、`destinationChainId`。

升级到 v4 后，v2 时代写入 `votes[旧键][member]` 的票仍然参与计数。旧票在写入时并不知道「源链是 ETH 还是 BSC」，因此它们在语义上是**链无关授权**：任何满足同一 7 元组的跨链上下文都能消耗这些票。

### 1.2 攻击路径

1. 某成员在旧版本下对交易 T（当时链对隐含为 A→ETH）投票，票存入旧键；
2. 升级到多链版本后，同一 7 元组在另一链对（如 A→BSC）被提出；
3. 旧票自动计入新上下文，若与少量新票相加达到阈值，即完成一次**未经该成员针对该链对授权**的记账。

### 1.3 双轨证据

`test/_poc_/P03_legacy_vote_reuse.js`（5 名成员、`required=2` ⇒ 有效阈值 3）：

| 步骤 | 观测 |
| --- | --- |
| 写入 2 张旧键票（m0、m1，写入后由 `votes(legacyId, member)` 读回校验为 true） | 成功 |
| m2 对「origin=1 → dest=31337」投出 1 张新票 | 触发 `acceptTransfer` |
| `bridge.hasCrossed(txHash)` | `true` |
| 收款人随后 `claim` | 成功，到账 `1000e18` |
| **本轮真实投票数** | **1（阈值 3）** |

`test/_holds_/I2_threshold_binding.js`：

| 用例 | 基线 | 修复态 |
| --- | --- | --- |
| H1 单张新票不执行 | 通过 | 通过 |
| H2 旧票 2 + 新票 1 是否执行 | 执行（断言 true） | 不执行（断言 false） |
| H3 三张全新票正常执行 | 通过 | 通过 |

## 2. 子项 B：记账一次性绑定导致不可逆顶替（韧性缺陷）

### 2.1 逻辑

`Bridge.acceptTransfer` 以 `transactionHash` 为唯一键做「只能接受一次」判定（`Bridge.sol:193`）：

```solidity
require(transactionsDataHashes[_transactionHash] == bytes32(0), "Bridge: Already accepted");
```

该键同时承担「防双花」与「防篡改」两项职责。一旦某个参数组合被接受，后续任何不同参数的接受都会失败；而合法领取又要求数据哈希与之一致（`:403`），因此错误参数一旦落账，正确参数的领取永久不可达。

### 2.2 双轨证据

`test/_poc_/P04_accept_takeover.js`：3 名成员以错误收款人完成记账后，

| 动作 | 结果 |
| --- | --- |
| `bridge.hasCrossed(txHash)` | `true`（键已被占用） |
| 合法收款人 `claim` | 回滚 `Bridge: Wrong transactionDataHash` |
| 其余成员以正确参数重新投票 | 未回滚但也不产生新绑定，合法收款人余额恒为 0 |

### 2.3 定级说明

该子项**不提供代码补丁**：把键从 `txHash` 放宽到「数据哈希」会重新打开同一交易被多次解释的口子（双花）。正确做法是运营层：错误记账的恢复必须走治理（owner 干预或合约升级），并在链下监控中对「同一 txHash 出现多个候选参数」告警。基线实现亦无任何恢复入口，建议在后续版本中引入事件化的争议流程。

## 3. 修复（子项 A）

文件：`src_fixed/merged/Federation.sol`（独立补丁 `src_fixed/F-002.patch`）

| 位置 | 修改 | 理由 |
| --- | --- | --- |
| `validateTransaction` | 仅统计 `votes[transactionIdMultichain][member]` | 授权必须绑定链上下文；旧键票不再参与计数 |
| `isVoted` | 同样只认新键 | 否则历史投票者会被旧键判定为「已投票」，无法重新投出新键票，形成死锁 |
| `isProcessed` | **保留**旧键判断（未改） | 历史已执行的交易不得因升级被再次执行，这是防双花所必需 |

升级注意：切换后，升级前只投过旧票、尚未达到阈值的交易将不再自动推进，需要成员按新键重新投票。该行为应在升级公告中明确。

编译校验：合并修复副本编译通过；`Federation` 出现两处「未使用参数」警告（旧键形参保留以维持函数签名），不影响 ABI。

## 4. 复现命令

```powershell
$d = 'E:\node-v16.20.2-win-x64\node-v16.20.2-win-x64'
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
$env:PATH = "$d;$env:PATH"
Set-Location "$root\_audit_cache\hh"
& "$d\node.exe" -r ".\scripts\polyfill.js" ".\node_modules\hardhat\internal\cli\cli.js" test `
  "$root\test\_poc_\P03_legacy_vote_reuse.js" `
  "$root\test\_poc_\P04_accept_takeover.js" `
  "$root\test\_holds_\I2_threshold_binding.js" --config hardhat.config.js
```

## 5. 观察项（不单独计为发现）

仓库部署脚本 `bridge/deploy/03_deploy_sideTokenFactory.js` 部署的是 **2 参** 的 `SideTokenFactoryV1`，而 `Bridge._createSideToken` 调用的是 **3 参** `createSideToken(name, symbol, granularity)`。按脚本从头部署时，创建侧链代币会因选择器不匹配而失败。该项属部署一致性缺陷，建议核对生产环境实际使用的工厂实现。

---

审计员 · 2026-12-05
