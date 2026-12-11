# 审计范围与方法

## 一、基线

| 项 | 值 |
|---|---|
| 仓库 | `relayprotocol/relay-settlement` |
| 分支 | `main` |
| commit | `e7843b64fa1cffb22600614022f3fb5731162f62` |
| tag | `v0.0.8`（2026-11-17） |
| 受版本控制文件 | 1370 |
| 克隆完整性 | 完整（无 `.git/shallow`） |

仓库历史为发布快照式提交（9 次提交对应 9 个 tag，作者固定为发布机器人），不存在逐个 PR 的开发历史。结论只建立在当前快照的语义上，不推测演化动机。

## 二、纳入范围

- Hub 主路径逐行：`RelayHub`、`RelayInbox`、`RelayInboxIdempotencyStore`、`RelayInboxMultisig`、`RelayMultisigSigner`、`RelayAllocator`、`RelayExecutor`、`Config`、`Utils`、`ERC20View`、三个 call-resolver、`MulticallRouter`、`RelayGenericMapping`。
- payload builder 全量接口核对，`EthereumVmPayloadBuilder`、`SolanaVmPayloadBuilder`、`LighterVmPayloadBuilder`、`GatewayVmPayloadBuilder` 逐行。
- `RelayDepository`、`RelayGatewayDepository`、`XERC20`、`XERC20Factory`、`XERC20Lockbox` 逐行。
- SVM 四个程序的指令面、PDA 派生、账户约束、提款验签、管理面、路由互锁。

## 三、不在范围

| 对象 | 原因 |
|---|---|
| `relay-protocol-oracle`（外部仓库） | 存款观测、attestation 生成、幂等键分配在此仓库，本次只看到接口另一侧 |
| 第三方依赖源码 | 按使用到的接口行为核对，不逐库审计 |
| 生产运维面 | 云账号、CI 凭据、部署私钥、DNS、监控 |
| `docs/audits` 下三份历史报告 | 按委托要求未打开，以保持结论独立 |
| 第三方 VM 的目标链实现 | 仅基于 Hub 侧 builder 代码判断 |

## 四、方法

1. 先建立信任边界与状态机，把"谁验证谁"和五条核心状态机（存款入账、快速存款、提款、结算、池子支取）画清楚，再对可疑点做代码走查。
2. 能在本地环境复现的写成 Foundry 用例；复现不了的明确标为推演，并写出推演所依赖的前提。
3. 每条结论给出文件与行号，报告中的行号对应基线快照。
4. 对每个已发现的疑点做一次反向检查：是否存在使其不成立的补偿控制。排除结果记入报告第 7 节。

## 五、信任假设

链上不验证"事实是否发生"，只执行"被签名的意图"。因此有三条假设贯穿全文：

- **H1**：同一笔源链事件只生成一个幂等键。链上的 `idempotencyKey` 是签名者选择的标签，不与该事件绑定。
- **H2**：`MINT` 使用的 `hubTokenId` 恒等于 `keccak256(chainId ‖ currency)`。链上不做推导，F-03 记录了两者不一致时的后果。
- **H3**：签名者不会对同一幂等键在过期后重签。链上有过期校验，但没有"过期后换键重签"的语义约束。

三条假设都落在被审快照之外，报告中对依赖它们的结论单独标注。

## 六、局限

1. 生产风控参数（`capacity`、`ratePerSecond`、`maxAgeSeconds`、`perOrderCap`、`feeBps`）与多签构成未提供，按最坏情况推演，未据此调整定级。
2. SVM 侧无 Rust 1.99.1 与 Anchor 环境，相关结论为静态推演，未做运行验证。
3. Lighter 手续费的实际扣减发生在目标链，本仓库只提供"Hub 侧零扣款"这一半证据，累计金额需 Lighter 侧记录才能量化。
4. 端到端复现价格与限额联动需要 mock 整条价格链路，本次按算术推演处理（F-08）。

## 七、执行纪律

审计全程只读被审仓库，未执行任何 Git 写操作；产物与源码分离；未打开历史审计报告；未对任何生产服务发起请求。PoC 只运行在本地链上。
