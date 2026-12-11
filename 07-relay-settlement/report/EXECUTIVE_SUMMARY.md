# Relay Settlement 审计摘要（可转发版）

审计基线：`v0.0.8` / `e7843b6` · 报告日期：2026-12-11

## 结论

链上代码的职责是"忠实执行被签名的意图"，不是"验证意图是否为真"。因此协议的安全下限由两个信任根决定：`ORACLE_ROLE` 背后的多签，与 `RelayAllocator` 的 owner。代码中的限额、幂等、最低输出只限制这两个根失效时的损失形状。本轮未发现无需任何前置条件即可凭空产生或大额转移资产的路径，但发现四条需要处理的 High 级问题。

## 需要立即处理的四条

### 1. Lighter 提现的手续费没有任何人承担（High）

`LighterVmPayloadBuilder.buildPayload` 从不给 `withdrawFee` 赋值（`:143`），而 payload 内的 `usdcFee` 是真实费用，由共享 depository 账户支付。allocator 的收费路径以 `withdrawFee != 0` 为前提（`RelayAllocator.sol:688-691`），因此这笔费用在 Hub 侧永不产生扣款。

每次正常提现都会发生，可无限重复，攻击者本金循环使用，成本只有 gas。已用三个 Foundry 用例复现：解码 payload 确认 `usdcFee = 5 USDC`，提交后 Hub 只扣本金、`WithdrawFeePaid` 事件计数为 0，连续三笔累计 15 USDC 由协议代付。

**修复**：`_buildTransferPayload` 返回时把 `usdcFee` 折算为 `withdrawFee`；或在 allocator 侧拒绝"payload 内含非零费用但 `withdrawFee == 0`"的组合。

### 2. `BasicCallResolver.execute` 没有调用者校验（High）

函数体没有任何权限判断，`sweeps` 的收款人与资产 id 全由调用者给出，而接口注释明确写着"残留资金不会被自动清扫"。任何地址都能把该实例上的 Hub 余额转走，也能以 resolver 身份执行任意调用。

已复现：给 resolver 记 1,000 USDC，无关地址直接领取成功；同一入口让 resolver 调用记录器，`msg.sender` 为 resolver。

**修复**：增加调用者白名单（至少限定为 `RelayExecutor`）；结算结束时强制清扫全部余额，使"残留"状态不发生。

### 3. `MINT` 的 `hubTokenId` 与提款侧推导值之间没有校验（High）

`RelayInbox` 把 `hubTokenId` 当参数直接铸造（`:278-285`），提款侧却现算 `keccak256(chainId ‖ currency)`（`RelayAllocator.sol:537`）。记账用传入值、扣账用推导值，二者不相等时资金会被锁在错误的桶里，链上不会报错也不会告警。

已复现：用 oracle 私钥对 `hubTokenId = keccak256("some-other-asset")` 的 MINT 签名，执行成功，该桶余额 1,000,000000，规范桶为 0。

这条不构成无权限攻击路径，前置条件是签名内容出错或口径漂移；但它位于主记账路径，且没有补偿控制。

**修复**：把 `MINT` 接口改为 `(chainId, currency, amount, to)` 由链上推导；兼容方案是加一条相等性 `require`。

### 4. 一个失效的幂等 source 会停摆全部结算（High，可用性）

`RelayInboxIdempotencyStore.isExecuted` 遍历外部 source 时没有 try/catch（`:96-113`）。任一 source revert，`markExecuted` 与 `RelayInbox.execute` 一并 revert，四类动作（MINT / BURN / TRANSFER / FAST_MINT）全部失效。

更麻烦的是 source 列表是 add-only，合约没有 `removeSource`（移除会让旧键重新"未执行"，重开重放窗口），而 `RelayInbox.IDEMPOTENCY_STORE` 是 `immutable`。事故处置只能"部署新存储 → 部署新 Inbox → 迁移角色"。

已复现：构造一个对 `bytes32(0)` 正常、对其它键 revert 的 source，它通过了注册探针，之后所有结算在进入动作前 revert。

**修复**：循环内加 try/catch 并保持 fail-closed；引入 source 版本化退役；把 `IDEMPOTENCY_STORE` 改为可治理替换。

## 架构层面的两条重要事实

**SVM 侧不存在链上多签。** 提款验签要求上一条指令恰为 144 字节的 `ed25519_program` 且公钥逐字节匹配（`relay-depository/src/lib.rs:1101-1165`）。多签程序与其 PDA 都没有对应私钥，产不出这样的指令。EVM 侧的 allocator 可以设成多签合约，SVM 侧不行——两个金库不在同一安全等级，而部署文档把它们并列为 "allocator"。若要与 EVM 对齐，需要改造 SVM 的验签入口，接受多签程序的 CPI 授权。

**限额与费用不是安全边界。** `rateLimiter = 0` 跳限额、`feeCalculator = 0` 跳费用，二者都由 oracle 的签名内容决定，代码注释对此有明确说明。另外，限额按 USD 折算且价格在分子（`RelayUsdRateLimiter.sol:308-326`），价格被压低 k 倍时单窗口容量放大 k 倍；该币种若长期处于签名价回退状态，限额实际上由求解器口径决定。

## 其余发现

| 编号 | 内容 | 等级 |
|---|---|---|
| F-06 | `tokenId` / 别名派生用 `abi.encodePacked(chainId, token)`，无长度边界，同时影响余额桶、价格路由、限额桶 | Medium |
| F-07 | burn 与放款无原子性；Atlas 的 gapless nonce 由请求方指定，可被抢占导致已烧提现失效 | Medium |
| F-08 | 压价放大限额闸门（算术推演，未端到端复现） | Medium |
| F-09 | `setAllocator` 静默生效；gateway 轮换不迁移存量 Circle 余额 | Low |
| F-10 | router 的 bundle 地址未强制 canonical bump（同一哈希最多 255 个合法地址） | Low |
| F-11 | `pay_fill` 的下溢安全依赖 `overflow-checks = true` | Info |
| F-12 | `settle` 清扫 bundle 地址上的残留 lamports | Info |
| F-13 | `FAST_MINT` 零地址限额器可跳过限额（设计自述） | Info |
| F-14 | payload builder 同时决定执行载荷与待签摘要，替换后旧摘要仍有效 | Info |

## 建议的修复顺序

1. **F-02、F-01**：改动小、收益直接，可在一次发布内完成；
2. **F-04**：影响全部结算入口，建议与存储合约的可替换性一并改，避免下次事故仍走迁移；
3. **F-03**：涉及 oracle 与 SDK 的接口同步，建议单独排期；
4. **F-09、F-10、F-11**：随下个版本一并处理，主要是可观测性与构建约束；
5. **F-05、F-06、F-08**：需要设计决策，不是补丁。

## 复现方式

```powershell
cd test_poc\evm
forge test        # 15 passed
```

工程通过 remapping 只读引用仓库源码，依赖锁定为 OpenZeppelin 5.3.0 与 solady `acd959a`（与仓库 `foundry.toml` 声明的 rev 一致）。

## 局限

生产风控参数与多签构成未提供，本报告按最坏情况推演；链下仓库 `relay-protocol-oracle` 不在范围内，幂等键与存款去重逻辑以假设形式表述；SVM 侧无 Rust 工具链，结论为静态推演；`docs/audits` 下历史报告未打开，结论独立于既有审计。
