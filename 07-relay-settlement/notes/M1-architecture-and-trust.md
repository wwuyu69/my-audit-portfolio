# Relay Settlement — M1 信任边界与架构分析（摘要版）

基线：`v0.0.8` / `e7843b64fa1cffb22600614022f3fb5731162f62`
方法：静态白盒阅读，未编译、未运行测试。完整分析见工作台 `10-m1/`。

## 一、结论

这套协议的链上部分是一台记账机：它不验证“事实是否发生”，只忠实执行“被签名的意图”。全部安全强度因此收敛到两个信任根——`ORACLE_ROLE` 背后的多签，以及 `RelayAllocator` 的 owner。两者之间没有职责分离，也没有 timelock。

在签名者诚实、参与者逐利的假设下，最实质的三个缺口：

1. **Lighter 提现的手续费无人回收**。builder 不返回 `withdrawFee`，而手续费由共享的 Lighter 账户支付，任何 spender 都可以反复提现把它耗空（`LighterVmPayloadBuilder.sol:143`；`RelayAllocator.sol:688-691`）。
2. **`BasicCallResolver.execute` 没有任何调用者校验**。谁都能构造 sweeps 列表，把该实例上的 Hub 余额转给自己，而接口文档明确说“残留资金不会被自动清扫”（`BasicCallResolver.sol:75-105`；`ICallResolver.sol:69-70`）。
3. **存款在链上没有身份**。EVM 存款事件四个字段全 non-indexed、无 chainId、无 nonce，`id` 由调用方自由填写；SVM 侧同样。去重完全外推到链下 indexer（`RelayDepository.sol:121-133`）。

在签名者可能出错或被胁迫的假设下，最实质的缺口：

4. **记账与扣账的口径不一致**。`MINT` 直接把 `hubTokenId` 当参数用，而提款侧是现算 `keccak256(chainId ‖ currency)`。两者若不严格相等就会串桶（`RelayInbox.sol:278-285` vs `RelayAllocator.sol:537`）。
5. **三条风控闸门可被同一份签名逐笔关掉**：`rateLimiter = 0` 跳过限额、`feeCalculator = 0` 跳过费用、`outAmountMinimum` 决定结算下限。
6. **SVM 金库在结构上不存在链上多签**。验签要求上一条指令恰为 144 字节的 `ed25519_program` 且公钥逐字节相等，多签程序产不出这种指令（`relay-depository/src/lib.rs:1150-1157`）。EVM 侧可以设多签合约，SVM 侧不行——两个金库不在同一安全等级。

## 二、资产流

```mermaid
flowchart LR
  U["用户"] -->|存入| OD["origin depository<br/>(EVM / SVM)"]
  OD -.->|事件| OR["relay-protocol-oracle<br/>(外部仓库)"]
  OR -->|"EIP-712 Execution"| IB["RelayInbox<br/>持 Hub OPERATOR_ROLE"]
  IB --> HUB["RelayHub<br/>ERC-6909 记账"]
  HUB --> EX["RelayExecutor"]
  EX --> AL["RelayAllocator<br/>owner 可换 builder"]
  AL --> PB["PayloadBuilder<br/>产出 payload + 待签哈希"]
  PB -.->|hashesToSign| SG["Lit / 多签签名者"]
  SG -.->|签名指令| DD["destination depository"]
  DD --> RC["收款人"]
```

实线是链上调用，虚线跨出信任域。三条虚线指向的对象（oracle 仓库、签名者、目标链）都不在本次代码范围内，因此审计能给出的最强结论是：**当链上收到任意合法签名时，损害的形状与上限是什么**。

## 三、权限集中度

| 位次 | 主体 | 单独作恶的结果 | 制衡 |
|---|---|---|---|
| 1 | `RelayInboxMultisig` 阈值内签名者 | 任意增发 / 搬走 Hub 全部余额 | 仅阈值 |
| 2 | `RelayAllocator` owner | 决定签名者签什么（替换 builder） | 无延时、无窗口 |
| 3 | 多签 owner | 改阈值与 signer 集合 | 无延时 |
| 4 | Hub `ADMIN_ROLE` | 自授 OPERATOR，等价第 1 项 | 多签 |
| 5 | SVM `allocator` 单钥 | 清空 SVM 金库 | 无（结构决定） |
| 6 | EVM `allocator` 地址 | 清空 EVM 存管 | 可设多签 |

我核对过是否存在“即使 owner 作恶也拦得住”的装置，结论是没有。仓库里唯一带权限防腐设计的是 `MulticallRouter`（禁止角色 renounce、禁止把角色授给自身），而它不在资金主路径上。

## 四、跨链接口的三个结构性认识

1. **不是消息传递，是“产哈希”**。Hub 不向目标链发消息，只用 builder 把提款意图编译成目标链指令与待签摘要，目标链自己重建并验签。因此 Hub 不需要知道目标链状态，也不会重试。
2. **burn 与放款之间没有原子性**。Hub 上的“提现完成”等于余额被烧掉的那一刻；目标链执行失败、签名者拒签、指令过期，都不会在 Hub 留下可回滚的状态。
3. **`tokenId` 的打包编码有边界歧义**。`keccak256(abi.encodePacked(chainId, currency))` 不做长度前缀，`("ab", 0xcdef)` 与 `("abc", 0xef)` 同值。同一缺陷同时影响价格路由键、Hub 余额身份、限额桶键三处，而 Stork 侧用定宽 `uint16` 拼接，说明这是局部疏漏而非统一约定。

## 五、需要运营方输入的四项

以下只靠代码读不出来，缺了它们 M2 的定级会悬空：

1. 生产风控参数（`capacity` / `ratePerSecond` / `maxAgeSeconds` / `perOrderCap` / `feeBps`）。仓库只有部署脚本，没有默认值。
2. 多签构成（signer 数量与阈值、owner 是否同一 Safe、是否有离线备份钥）。
3. 链下去重键（indexer 消费存款事件时用的唯一键）与 `idempotencyKey` 的生成逻辑——两者都在快照之外。
4. arc-gateway 底层资产的可控性与储备核算方式，这决定 xERC20 特权通道的风险等级。

## 六、下一步

M2 按“可本地复现 + 影响直接”排序，前六项已列入 `10-m1/README.md` §5。SVM 侧在补齐 Rust/Anchor 环境之前只做静态推导，结论单独标注可信度。
