# 发现索引

基线 `e7843b6`。等级判定标准见 `report/FINAL-AUDIT-REPORT.md` 第 4 节；每条的行号、攻击路径、PoC 结果与修复建议见该报告第 6 节对应小节。

| 编号 | 标题 | 等级 | 状态 | 位置 |
|---|---|---|---|---|
| F-01 | `BasicCallResolver` 无调用者校验，残留资金可被任何人取走 | High | 已复现 | `BasicCallResolver.sol:75-105` |
| F-02 | Lighter 提现手续费在 Hub 侧恒为零，可无限重复 | High | 已复现 | `LighterVmPayloadBuilder.sol:143`；`RelayAllocator.sol:688-691` |
| F-03 | `MINT` 的 `hubTokenId` 缺少链上一致性校验 | High | 已复现 | `RelayInbox.sol:278-285` |
| F-04 | 单一失效的幂等 source 停摆全部结算，且无摘除动作 | High | 已复现 | `RelayInboxIdempotencyStore.sol:96-113` |
| F-05 | SVM 提款授权被限制为单把 ed25519 公钥 | Medium | 静态确认 | `relay-depository/src/lib.rs:1101-1165` |
| F-06 | `tokenId` / 别名派生使用无语义边界的打包拼接 | Medium | 静态确认 | `Utils.sol:13-18`、`:24-30` |
| F-07 | burn 与放款无原子性，第三方 VM 的 nonce 可被抢占 | Medium | 推演 | `RelayAllocator.sol:526-545` |
| F-08 | 价格被压低时限额闸门的单窗口容量被放大 | Medium | 推演 | `RelayUsdRateLimiter.sol:308-326` |
| F-09 | 存管 `setAllocator` 静默生效；gateway 轮换不迁移存量余额 | Low | 已复现 | `RelayDepository.sol:97-102`；`RelayGatewayDepository.sol:162-169` |
| F-10 | router 的 bundle 地址未强制 canonical bump | Low | 静态确认 | `relay-router/src/lib.rs:815-820` |
| F-11 | `pay_fill` 的减法安全性依赖编译器溢出检查 | Informational | 静态确认 | `relay-router/src/lib.rs:1273` 起 |
| F-12 | `settle` 会清扫 bundle 地址上的残留 lamports | Informational | 静态确认 | `relay-router/src/lib.rs:322-333` |
| F-13 | `FAST_MINT` 可通过零地址限额器完全跳过限额 | Informational | 代码注释自述 | `RelayInbox.sol:346`、`:360-374` |
| F-14 | payload builder 同时决定执行载荷与待签摘要 | Informational | 静态确认 | `RelayAllocator.sol:517-560` |

## 按影响面归类

**资金损失**：F-01、F-02、F-03、F-06（需构造条件）、F-07（需目标链条件）。

**可用性**：F-04（全 Hub 停摆）、F-07（单笔悬空，可批量制造）。

**信任下限**：F-05（SVM 单钥）、F-08（限额依赖价格口径）、F-13（限额可被签名内容关闭）。

**可观测性**：F-09（换钥零日志）、F-10（哈希与地址不再一一对应）、F-14（摘要归属不可判）。

## 已排除的方向

报告第 7 节记录了三处经实测或逐行确认后排除的疑点：`ERC20View` 绕过 allowance、`executeMultiple` 的 try/catch 吞错、提款请求的重入。SVM 侧另有两处正向确认：`used_request` PDA 的重放保护闭合；`execute_transfer_routed` 的栈高限制与 depository 侧互相印证。
