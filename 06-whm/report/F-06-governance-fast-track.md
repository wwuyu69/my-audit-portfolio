# F-06 · 治理 fast-track 与同一 Safe 跨两链

**定级**：P2 — 代码与配置已证实，签名人重叠未验证 — 未补丁（设计）

## 位置

- `contracts/src/governance/GovernanceExecutor.sol:278-282` — fast-track 分支
- `contracts/src/governance/GovernanceExecutor.sol:19-28` — 时序常量与上下界
- `migrations/envs/prod/governance-ethereum.env:12-17`
- `migrations/envs/prod/governance-base.env:12-17`
- `migrations/envs/prod/psm-base.env:41,44,57`
- `migrations/actions/governance/deploy.ts:355-367` — 迁移会链上核对阈值与成员数

## 一、fast-track：否决窗只约束别人

`execute` 对任何人是开放的。唯一与调用者相关的是这一段：

```solidity
bool fastTracked = block.timestamp < record.executableAt
    && $.actionAuthorities[actionId_] == AUTHORITY_GOVERNANCE && msg.sender == $.vetoer;
```

`vetoer`（技术委员会 Safe）可以在 `executableAt` 之前**立即**执行一条已排队的治理动作，跳过 24h 否决窗，并发出 `ActionFastTracked`（`:311`）。这是设计上的应急通道，我把它记下来是因为它决定了下一条的权重：如果同一个主体同时是两条链的 `vetoer`，那么"跨链制衡"在签名人层面并不存在。

## 二、同一个地址承担多个角色

`0xD557…81E7`（截断）同时出现在：

| 角色 | 出处 |
| --- | --- |
| `ETHEREUM_TC_SAFE` | `governance-ethereum.env:12` |
| `BASE_TC_SAFE` | `governance-base.env:12` |
| `VAULT_GUARDIAN` | `psm-base.env:41` |
| `VAULT_TREASURER` | `psm-base.env:44` |
| `VAULT_NEW_OWNER` | `psm-base.env:57` |

迁移确实会读链上核对：`getThreshold()` 与 `getOwners()` 必须与 env 里的 `4` / `7` 一致，否则抛错（`migrations/actions/governance/deploy.ts:355-367`）。所以"4-of-7"这个**数字**是可信的。

但两个链上的 Safe 实例是各自独立的合约，它们的**签名人集合是否同一组人**只能读链上 `getOwners()`。我没有 RPC，标未验证。如果重叠，那么同一批 4 个签名即可同时推动 Ethereum 与 Base 两条链的治理动作与 fast-track。

## 三、时序零余量

```
VETO_PERIOD_SECONDS=86400          # = MIN_VETO_PERIOD（GovernanceExecutor.sol:19）
EXECUTION_GRACE_PERIOD_SECONDS=604800  # = MIN_EXECUTION_GRACE_PERIOD（:21）
```

部署值就是代码允许的最短值。`_validateTiming`（`:478-491`）允许治理把这两个值调长，但**不能调短**——所以零余量是部署时的选择，不是代码强制的。这一条不是缺陷，是"配置压在下限"的事实，值得在评审治理参数时看到。

## 建议

1. 采集两链 `getOwners()` 并比对；若重叠，在治理文档里明确写出"同一签名人集合同时控制两条链的 fast-track"，而不是让读者从地址相同去推断；
2. 考虑让 fast-track 只对 `TechnicalCommittee` authority 的动作生效，或把它限制在一组白名单 selector 上；
3. 把 `VETO_PERIOD` 从 24h 抬起（哪怕到 48h），给否决方留出跨时区协调的余量。

## 说明

这一条不构成"可被外部利用"的漏洞：能触发 fast-track 的地址本身就是治理主体。我把它列出来，是因为审计报告里应当出现"谁能在多短的时间内改掉什么"，而这一项在仓库里只能靠读 env 才能拼出来。
