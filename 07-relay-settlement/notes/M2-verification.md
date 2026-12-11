# Relay Settlement — M2 漏洞验证报告

基线 `v0.0.8` / `e7843b6`。EVM 侧在本地 Foundry 环境实测（15 个用例全通过），SVM 侧静态推演并单独标注。本报告只写已验证的内容与明确标注的推演，不对未复现的现象给结论。

## 一、已实锤的问题

| 编号 | 问题 | 触发条件 | 已核实的影响 | 严重度（M3 统一后） |
|---|---|---|---|---|
| F-01 | `BasicCallResolver.execute` 无调用者校验 | 任何地址 | 取走实例上的残留资金；以 resolver 身份执行任意调用 | High |
| F-02 | Lighter 提现手续费在 Hub 侧零扣减 | 任何 spender，正常提现 | 每次提现由协议代付 1–3 USDC（上限可配），可无限重复；无链上回收路径 | High |
| F-03 | `MINT` 的 `hubTokenId` 无链上一致性校验 | 签名内容错误或口径漂移 | 记账桶与扣账桶可分离，且链上不可检测 | High |
| F-04 | 单个失效的幂等 source 停摆全部结算 | 无需对手动作 | Hub 记账完全停止；source 为 add-only，恢复需部署新存储并迁移 Inbox | High |
| F-09 | `setAllocator` 零日志；gateway 轮换不迁移存量余额 | owner 换钥 | 换钥不可观测；旧钥对旧余额保有支配权 | Low |

> 编号已与定稿报告对齐（V-1…V-5 对应 F-01…F-04、F-09）。本文件保留 M2 阶段的验证过程与当时的判断差异，最终定级以 `Relay-Settlement-审计报告-v0.0.8.md` 为准；V-3 从"结构性"上调为 High 的理由见定稿报告 F-03。

### V-1 的验证要点

给 resolver 记 1000 USDC 的 Hub 余额，`address(0xA11CE)` 直接构造 sweeps 领取，余额全额转出。同一入口还能让 resolver 以自身身份调用任意目标，因此对该实例持有的任何 allowance 同样可用。

### V-2 的验证要点

构造 `usdcFee = 5_000_000` 的 Lighter 提现：解码待签 payload 确认费用字段存在且为 5 USDC；提交后 Hub 只扣本金，`WithdrawFeePaid` 事件计数为 0；连续三笔累计 15 USDC 由 depository 账户承担，Hub 侧零扣款。builder 的 `withdrawFee` 返回恒为 0（`LighterVmPayloadBuilder.sol:143`），而 allocator 的收费路径以非零为前提（`RelayAllocator.sol:688-691`）。

### V-3 的验证要点

用 oracle 私钥对一条 `MINT` 签名，`hubTokenId` 设为一个与 `keccak256(chainId ‖ currency)` 无关的值：执行成功，该桶余额 1,000,000000，规范桶为 0。签名有效、角色检查通过、幂等键被消费——整条路径没有任何环节发现 id 不对。对照组使用规范 id 时两侧一致。

### V-4 的验证要点

构造一个对 `bytes32(0)` 正常、对其它键 revert 的 source，它能通过注册探针。注册后 `isExecuted`、`markExecuted`、`RelayInbox.execute` 全部 revert；移除 source 之前，四类动作（MINT / BURN / TRANSFER / FAST_MINT）一并失效。

### V-5 的验证要点

`setAllocator` 成功后日志条数为 0；同一交易内完成换钥，无延时。把 Circle 的 GatewayWallet 常量地址用 mock 替换后：换钥前存入 100 USDC 记在旧 allocator 名下，换钥后再存 50 USDC 记在新名下，旧名下余额不动。

## 二、已验证的架构约束（不是漏洞，但影响风险评级）

1. **SVM 提款授权被限制为单把 ed25519 公钥**。验签只接受 `ed25519_program` 指令且要求公钥逐字节匹配；多签程序与其 PDA 都没有对应私钥，产不出该指令。因此即使 EVM 侧配成 3/5 多签，SVM 侧等效密钥仍是单钥，两侧安全等级不同。
2. **SVM router 的重放保护是委托式的**。`settle` 不落"已结算"状态，跨交易去重完全依赖 depository 的 `used_request` PDA（以整请求哈希为 seed 并 `init`）。router 自身不构成独立防线。
3. **bundle 地址非唯一**。`require_bundle_address` 使用调用者提供的 bump 做 `create_program_address`，同一哈希最多对应 255 个合法地址；因 recipient 被 allocator 签名钉死，未构成资金路径，但任何以哈希为键的链上监控会失准。
4. **`pay_fill` 的减法安全性依赖 `overflow-checks = true`**（三个 crate 均已开启）。任何为性能关闭它的构建改动，会把"下溢回滚"变成"静默取到巨额"。

## 三、基于代码逻辑的高危推演（未实锤）

| 编号 | 推演 | 缺口 |
|---|---|---|
| R-1 | 压价把限额闸门单窗口容量放大 k 倍 | 需要 mock 整条价格链路才能端到端复现 |
| R-2 | Atlas gapless nonce 被第三方抢占，导致已烧提现永久失效 | 目标链侧无本地实现 |
| R-3 | 第三方 VM 重放保护不足导致一次 burn 两次支付 | 同上；EVM/SVM 主路径已核对为闭合 |
| R-4 | 停摆事故的完整恢复时长 | 需要真实部署与角色迁移流程 |

R-1 的算例：`usdValue = amount × usdPrice / 10^decimals` 且价格在分子，价格压到 P/k 时同一窗口内可搬运的真实价值放大 k 倍。**修正 M1 的一处表述**：同币种收费的费率是数量百分比，与价格无关，压价只放大限额、不降低手续费；只有跨币种收费时才两者叠加。

## 四、修复方向（供讨论，未实施）

1. **V-1**：`execute` 增加调用者白名单（至少限定为 `RelayExecutor` 或已注册 solver），或在结算结束时强制清扫全部余额。
2. **V-2**：`buildPayload` 返回 `withdrawFee`（Lighter 可直接把 `usdcFee` 折算到费用币种的同一单位），让费用从请求方扣；或由 allocator 在 burn 时额外扣除等额。
3. **V-3**：把 `MINT` 的接口改为 `(chainId, currency, amount, to)`，由链上推导 `hubTokenId`；若为兼容必须保留原字段，则加一条 `require(hubTokenId == Utils.generateTokenId(...))`。
4. **V-4**：`isExecuted` 的循环加 try/catch，失败按"不可判定"处理并保留 fail-closed 语义；同时补一个受控的 source 退役流程（例如用版本号而非移除位）。
5. **V-5**：`setAllocator` 增加事件与两步确认（`Ownable2Step` 式）；gateway 变体在换钥时显式记录"旧余额仍归旧钥"，并在链下台账中标出待迁移金额。

## 五、结论

五个实测问题里，只有 V-2 具备"无需特权、每次必现、可无限重复"的组合特征；V-1 需要一个前置条件（存在共享实例且有残留）；V-3 需要外部输入出错才转化为损失；V-4 是可用性风险，但恢复成本被我低估；V-5 是可观测性风险，直接影响事故响应。

四份文档中 `verified-pocs.md` 给出每个用例的断言口径，`svm-release-bundle.md` 与 `svm-allocator-single-key.md` 给出 SVM 侧的逐行依据，`blast-radius.md` 给出破坏力边界。所有 PoC 都在 `test_poc/evm/`，可直接重跑。
