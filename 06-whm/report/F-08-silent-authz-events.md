# F-08 · 关键授权变更不发事件

**定级**：P3 — 已证实 — 未补丁（建议级）

## 位置

逐个 setter 查过有没有 `emit`，结论是分裂的：PSM 与 Governance 那边的配置变更都有事件，消息层这边大量静默。

| 合约 | 静默的 setter | 行号 |
| --- | --- | --- |
| `MessageReceiver` | `setOwner`、`setAuthorizedEmitter` | `:80-82`、`:84-86` |
| `MessageEmitter` | `setOwner` | `:67-69` |
| `BasejumpEmitter` | `setOwner`、`setLanding`、`setNttManager`、`setAssetFee` | `:153-167` |
| `BasejumpReceiver` | `setLanding` | `:43-45` |
| `BasejumpLanding` | `setOwner`、**`setAuthorizedBridge`** | `:145-147`、`:149-151` |
| `IntentEmitter` | `setOwner`、`setNttManager`、`setIntentReceiver` | `:161-177` |
| `OracleReceiver` | **`setOracle`**、`setMaxPriceAge` | `:70-72`、`:74-76` |
| `ZecUtxoEmitter` | `setOwner`、`setZecNttManager`、`setNearNttManager` | `:148-160` |

对照：`IntentReceiver.setEmitter` 是有事件的（`EmitterUpdated`，`:212-215`），`GovernanceExecutor` 的每个 setter 都有事件（`:349, 360, 370`）。

## 影响

最该有事件而最没有的两个，正好是权限最大的两个：

- `BasejumpLanding.setAuthorizedBridge`——授予**整池**支付权（见 F-02）；
- `MessageReceiver.setAuthorizedEmitter`——授予**入站消息**权（见 F-03）。

后果是监控方无法只靠日志发现"池子的支付授权换了人"或"某条链的入站 emitter 被改"。对 F-02 / F-04 这类敞口，检测手段只剩"事后读 storage 与快照对比"。

这不是漏洞级别的问题——它单独不可利用。但它让所有基于事件的检测在这两处失效，所以单独列出。

## 建议

给这四个 setter 加事件，至少：

```solidity
event AuthorizedBridgeUpdated(address indexed bridge, bool enabled);
event AuthorizedEmitterUpdated(uint16 indexed chainId, bytes32 emitter);
event OwnerUpdated(address indexed previous, address indexed next);
```

不需要改存储布局，不需要改接口语义。加事件本身不改变任何行为，风险为零。
