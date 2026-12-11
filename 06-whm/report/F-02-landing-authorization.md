# F-02 · Landing 支付授权不分资产、不分走廊

**定级**：P1 — 已证实 — 未补丁（建议级）

## 位置

- `contracts/src/basejump/BasejumpLanding.sol:29` — `mapping(address => bool) public authorizedBridges`
- `contracts/src/basejump/BasejumpLanding.sol:58-60` — 判权只有地址，没有资产
- `contracts/src/basejump/BasejumpLanding.sol:80-95` — `transfer` 用 `sourceAsset` 只查 `destAssetFor`
- `migrations/definitions/basejump-ethereum/index.ts:31-33` — 仓库自己承认

## 路径

`BasejumpLanding.transfer(sourceAsset, amount, recipient, data)` 只做两件事：`authorizedBridges[msg.sender]` 为真、`destAssetFor[sourceAsset]` 非零。`sourceAsset` 不校验它属于哪条走廊，`recipient` 由调用方给，`amount` 无上限。

于是被授权的地址可以：

1. 用**任何**注册过映射的 `sourceAsset` 换出**任何** `destAsset` 的池子余额；
2. 指定任意 `bytes32` 收款人；
3. 一笔转走整池。

仓库自己的注释把这个后果写得很清楚：

> the landing does not scope a bridge to an asset (`transfer` reads `destAssetFor` for whatever source asset it is handed), so this receiver gains authority over the whole pool, EURC included.
> — `migrations/definitions/basejump-ethereum/index.ts:31-33`

## 影响

授权粒度是**整池**而不是"这条走廊的这个资产"。任何一个被授权的 bridge（当前每个走廊一个 receiver，加上历史遗留组件，见 F-04）被攻陷或配置错误，等于整池可动。这不是理论后果：`authorizedBridges` 的集合只增不减地随走廊数量增长，每加一条走廊就多一个整池权限持有者。

## 为什么我没有打补丁

修它要改 `IBasejumpLanding` 的接口（`transfer` 需要知道调用者服务的资产，或授权表要变成 `(bridge, sourceAsset) => bool`），还要同步改 `contracts/scripts/basejump-landing/addRoute.ts` 生成的 calldata。这是一次接口变更，涉及部署脚本与已部署合约的迁移路径，不该由审计单方面决定。

## 建议

1. 授权表改成 `mapping(address => mapping(address => bool))`：`authorizedBridgeFor[bridge][sourceAsset]`；
2. `transfer` 里校验 `authorizedBridgeFor[msg.sender][sourceAsset]`，其余逻辑不动；
3. `setAuthorizedBridge` 加事件（见 F-08）——这条授权现在没有任何链上痕迹；
4. 迁移里把撤权写成步骤，而不是注释里的运维提醒（见 F-04）。

代价：每加一条走廊多一次授权调用。换来的是"一个被攻陷的 receiver 只能动它那条走廊的余额"，而不是整池。

## 验证

静态即可确认，不需要用例：判权函数体只有一行（`:58-60`），`transfer` 的资产来源只有 `destAssetFor[sourceAsset]` 一次查表（`:84-85`）。仓库注释与代码一致。
