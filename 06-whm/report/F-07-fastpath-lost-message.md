# F-07 · 快路消息丢失后用户无认领入口

**定级**：P2 — 已证实 — 未补丁（建议级）

## 位置

- `contracts/src/basejump/BasejumpLanding.sol:80-95` — 支付只能由 `authorizedBridges` 发起
- `contracts/src/basejump/BasejumpLanding.sol:159-162` — 或由 owner `withdraw`
- `migrations/definitions/basejump-ethereum/index.ts:45-48` — 仓库自己记的待办

## 路径

快路 VAA 已由守护者签名、但永远不被投递（中继停了、Wormhole 该链出问题）。此时源链的 NTT 结算已经完成，gross 已经进了 `BasejumpLanding` 的余额，而收款人拿不到 net。

landing 没有"凭 VAA 认领"的路径：

- `transfer` 要求 `authorizedBridges[msg.sender]`——收款人不是被授权的 bridge；
- `fulfillPending` 只推进队列头，队列里没有这笔钱（快路消息没到，就没有入队记录）；
- `withdraw` 只有 owner 能调。

所以用户的钱在池子里，**赎回权在 owner 手上**。

对照 Intents：VAA 本身就是提款凭证，任何人任何时候都能提交（`IntentReceiver.sol:82`），没有这一层依赖。这条差异在仓库的待办里被记下来了：

> Nothing relays the fast path. See docs/basejump/spec.md "Relaying".
> — `migrations/definitions/basejump-ethereum/index.ts:48`

## 影响

不是"钱丢了"，是"钱的认领权从用户转移到了 owner"。在池子流动性充足时这只是一个可用性问题；在池子被 F-02 或 F-07 自身的缺口抽干时，它决定了用户能不能拿回自己的部分。

## 建议

给 landing 增加一条无许可的认领路径：持有快路 VAA 的人可以直接调用，由 landing 自己验签（或由 receiver 转交一个 `claim(vaa)`），把该 VAA 的 `amount` 付给 `recipient`，并把 VAA hash 标记为已用。这条路径与 F-01 的补丁天然衔接——补丁已经要求"付款必须有已释放的结算"，认领路径可以复用同一份台账。

## 与 F-01 的关系

F-01 的补丁没有改变这一条：它让付款必须先有结算凭证，但没有让"没有消息时用户能自己来取"。两者是同一枚硬币的两面：F-01 管"消息不能先于结算"，F-07 管"结算不能困在池子里"。
