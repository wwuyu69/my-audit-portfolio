# Relay Settlement 协议安全审计报告

| 项 | 内容 |
|---|---|
| 审计对象 | `relayprotocol/relay-settlement` |
| 审计基线 | `e7843b64fa1cffb22600614022f3fb5731162f62`（tag `v0.0.8`，2026-11-17） |
| 审计范围 | 快照内 EVM 合约、SVM 程序与链下工具的关键路径 |
| 审计方式 | 静态白盒阅读 + 本地 Foundry 实测（EVM）+ 逐行推演（SVM） |
| 报告状态 | 定稿待审 |
| 日期 | 2026-12-11 |

---

## 1. 项目概述

Relay Settlement 是一个多链结算协议。它在一条自有 EVM 链（Hub，chainId `537713`）上维护跨链余额账本，在源链与目标链上各部署一套存入/放款合约，并通过链下签名者把 Hub 的提款意图翻译成目标链可执行的指令。

协议的资金路径分四段：

1. 用户在源链的 depository 存入资产，合约只发事件，不记账；
2. 链下 oracle 观测事件并签署一份 EIP-712 的 `Execution`，提交到 Hub 的 `RelayInbox`；
3. `RelayInbox` 调用 `RelayHub` 增减 ERC-6909 余额；`RelayExecutor` 结算订单；`RelayAllocator` 在提款时销毁 Hub 余额并调用 payload builder 产出目标链指令与待签摘要；
4. 链下签名者（Lit Actions 或多签）对摘要签名，目标链 depository 自行重建哈希、验签、放款。

参与本次审计的三类运行时：

| 运行时 | 目录 | 说明 |
|---|---|---|
| EVM（Hub） | `contracts/relay-chain/contracts` | Hub 记账、提款产出、价格/限额/费用、池子、11 个 payload builder |
| EVM（存管） | `contracts/depository-evm`、`contracts/xerc20` | 源链收款与目标链放款；xERC20 限额桥 |
| SVM | `contracts/depository-svm`、`contracts/router-svm`、`contracts/gateway-depository-svm` | Solana 侧存管、路由与 Circle Gateway 变体 |

## 2. 审计范围与方法

### 2.1 纳入范围

- Hub 主路径逐行：`RelayHub`、`RelayInbox`、`RelayInboxIdempotencyStore`、`RelayInboxMultisig`、`RelayMultisigSigner`、`RelayAllocator`、`RelayExecutor`、`Config`、`Utils`、`ERC20View`、三个 call-resolver、`MulticallRouter`、`RelayGenericMapping`。
- payload builder 全量接口核对，`EthereumVmPayloadBuilder`、`SolanaVmPayloadBuilder`、`LighterVmPayloadBuilder`、`GatewayVmPayloadBuilder` 逐行。
- `RelayDepository`、`RelayGatewayDepository`、`XERC20` 三件套、`XERC20Factory`、`XERC20Lockbox` 逐行。
- SVM 四个程序的指令面、PDA 派生、账户约束、提款验签、管理面、路由互锁。

### 2.2 不在范围

- 链下仓库 `relay-protocol-oracle`：存款观测、attestation 生成、幂等键分配均在此仓库，本报告中相关结论以"假设"形式给出。
- 第三方依赖源码（OpenZeppelin、solady、crate 依赖）不逐一审计，但在影响判定时核对了所用接口的实际行为。
- 生产运维面（云账号、CI 凭据、部署私钥、DNS、监控）。
- `docs/audits` 下三份第三方历史报告：按委托要求未打开，以保持结论独立。

### 2.3 方法

先建立信任边界与状态机（M1），再对每个可疑点做代码走查到可判定的深度，能用本地环境复现的写成 Foundry 用例（M2），复现不了的明确标为推演。EVM 侧 15 个用例全部通过；SVM 侧因本机无 Rust 1.99.1 与 Anchor 环境，全部为静态推演，报告中对这类结论单独标注可信度。

## 3. 信任假设与架构边界

### 3.1 链上从不验证"事实"，只执行"意图"

Hub 侧的记账动作完全由签名内容定义。`RelayInbox` 校验的是"谁签的、签名覆盖了什么、有没有过期、这个键有没有用过"，不校验"这笔存款是否真的发生过"。相应地，提款侧销毁的是 Hub 余额，放款发生在另一条链上，两者之间没有原子性。

由此得到本报告的基本判断：**协议的安全强度等于两个信任根的强度**——`ORACLE_ROLE` 背后的多签，和 `RelayAllocator` 的 owner。代码层面的限额、幂等、最低输出只限制这两个根失效时的损失形状，不对它们构成约束。

### 3.2 两个信任根之间没有职责分离

部署记录显示 `RelayInbox` 与 `RelayExecutor` 共用同一个 `oracleMultisig`，而 Hub 的 `ADMIN_ROLE`、Allocator 的 owner、多签的 owner 通常落在同一个 Safe 上。链上不存在 timelock、二次确认或事后告警窗口：`setPayloadBuilder` 改变"签什么"，`setAllocator` 改变"谁放款"，`addSigner`/`setThreshold` 改变"谁签"，三者都即时生效。

### 3.3 跨链段的三个硬边界

1. **burn 与放款无原子性**：Hub 上的提现以余额被销毁为完成标志，目标链失败不会回滚。链上没有 cancel、refund 或"待确认"状态。
2. **payload builder 同时决定"执行什么"与"签什么"**：`payloads[hash]` 与 `hashesToSign[hash][i]` 均不记录 builder 身份，替换 builder 后旧摘要依然有效，且某条历史摘要属于哪个 builder 在链上判不出。
3. **幂等键由签名者提供**：`idempotencyKey`、`params.nonce`、`request.nonce` 都是签名内容的一部分，链上只保证"同一个键不复用"，不保证"同一笔真实业务只用一个键"。

### 3.4 SVM 侧的结构性不对称

EVM 存管的 `allocator` 可以是多签合约（走 EIP-1271），SVM 存管的 `allocator` 在验签机制上被限制为一把原始 ed25519 公钥。两个金库因此不在同一安全等级，详见 F-05。

## 4. 严重性分类

| 等级 | 判定标准 |
|---|---|
| Critical | 无需特权即可直接、即时、大额转移或凭空产生资产 |
| High | 无需特权即可造成资产损失，或缺失的校验位于主记账路径且无补偿控制；或治理面可单方面接管资金 |
| Medium | 需要特定前置条件（签名者错误、外部依赖变化、目标链条件）才造成损失；或架构约束显著降低安全下限 |
| Low | 影响可观测性、可迁移性或特定边界的正确性，单独不构成资金损失 |
| Informational | 设计取舍、代码卫生、对运维的约束，需要知晓但无需修复 |

## 5. 漏洞总览

| 编号 | 标题 | 严重性 | 状态 |
|---|---|---|---|
| F-01 | `BasicCallResolver` 无调用者校验，残留资金可被任何人取走 | High | 已复现 |
| F-02 | Lighter 提现手续费在 Hub 侧恒为零，可无限重复 | High | 已复现 |
| F-03 | `MINT` 的 `hubTokenId` 缺少链上一致性校验 | High | 已复现 |
| F-04 | 单一失效的幂等 source 停摆全部结算，且无摘除动作 | High | 已复现 |
| F-05 | SVM 提款授权被限制为单把 ed25519 公钥 | Medium | 静态确认 |
| F-06 | `tokenId` / 别名派生使用无语义边界的打包拼接 | Medium | 静态确认，待可行性枚举 |
| F-07 | burn 与放款无原子性，第三方 VM 的 nonce 可被抢占 | Medium | 推演 |
| F-08 | 价格被压低时限额闸门的单窗口容量被放大 | Medium | 推演 |
| F-09 | 存管 `setAllocator` 静默生效；gateway 轮换不迁移存量余额 | Low | 已复现 |
| F-10 | router 的 bundle 地址未强制 canonical bump | Low | 静态确认 |
| F-11 | `pay_fill` 的减法安全性依赖编译器溢出检查 | Informational | 静态确认 |
| F-12 | `settle` 会清扫 bundle 地址上的残留 lamports | Informational | 静态确认 |
| F-13 | `FAST_MINT` 可通过零地址限额器完全跳过限额 | Informational | 代码注释自述 |
| F-14 | payload builder 同时决定执行载荷与待签摘要 | Informational | 静态确认 |

---

## 6. 漏洞详情

### F-01 `BasicCallResolver` 无调用者校验，残留资金可被任何人取走

**严重性**：High
**位置**：`contracts/relay-chain/contracts/call-resolvers/BasicCallResolver.sol:75-105`；接口契约见 `ICallResolver.sol:69-70`

**描述**

`BasicCallResolver.execute(ExecuteAndWithdrawRequest, bool, bytes)` 是 `external nonReentrant`，函数体没有任何调用者判断。它先按 `data` 解码出的 `calls` 逐个执行任意调用，再按 `sweeps` 把本合约在各 token 上的 Hub 余额全额转给 `sweeps[i].recipient`——而 `sweeps` 完全由调用者提供。

接口注释明确写着 "resolver 留下的资金不会被自动清扫"，也就是残留是预期状态。残留的领取权在链上没有任何归属。

**攻击路径**

1. 某次结算中，resolver 持有未扫出的中间资产（跨币种兑换的余量、被部分消费的输入等）；
2. 任何地址构造 `sweeps = [{recipient: 自己, tokenId: 残留资产的 id}]`，`calls` 传空数组；
3. 调用 `execute`，余额全额转入攻击者账户。

同一入口还能以 resolver 身份执行任意 `calls`。若该实例对任何 ERC20 留有 allowance、或被授予过任何角色，这些权限同样可被第三方用完。

**PoC 结果（`test_poc/evm/test/Poc_ResolverSweep.t.sol`）**

- `test_leftoverDustIsClaimableByAnyone`：给 resolver 记 1,000 USDC，攻击者 `0xA11CE` 直接领取，余额归零，用例通过。
- `test_arbitraryCallRunsAsResolver`：攻击者让 resolver 调用记录器，记录到的 `msg.sender` 为 resolver 地址，证明身份被继承，用例通过。
- `test_noCallerCheckOnExecute`：从与协议无关的地址 `0xDEAD` 调用成功，用例通过。

**现实权重**

取决于两点：协议是否部署了共享实例（`deployments/contracts/prod.json` 的 `utils.basicCallResolver` 字段存在，但仓库部署脚本中找不到创建它的代码），以及 solver 是否会将资产留在该实例上。两点都成立时，这是零门槛取款。

**修复建议**

1. 在 `execute` 上增加调用者限制，至少限定为 `RelayExecutor` 或已注册的 solver 白名单；
2. 结算结束时强制清扫 `returnTokens` 覆盖不到的全部余额，或把残留直接退回 executor，使"残留"这一状态不发生；
3. 若该实例仅作为参考实现，部署脚本中应避免把它登记为共享组件，或在文档中标注"禁止持有余额"。

---

### F-02 Lighter 提现手续费在 Hub 侧恒为零，可无限重复

**严重性**：High
**位置**：`contracts/relay-chain/contracts/payload-builders/LighterVmPayloadBuilder.sol:143`、`:413-443`；`contracts/relay-chain/contracts/RelayAllocator.sol:688-691`、`:724-745`

**描述**

`buildPayload` 的返回语句为 `return (_buildTransferPayload(chainId, depository, params), withdrawFee);`，其中 `withdrawFee` 从未赋值，恒为 `(address(0), 0)`。

与此同时，payload 内的 `usdcFee` 由 `params.data` 携带并被写进待签内容（`:413-443`），该费用在 Lighter 侧由共享 depository 账户支付（`:22-23`、`:83-87` 的注释自述每笔 1–3 USDC）。

在 allocator 侧，收费路径以 `withdrawFee.amount != 0` 为前提：`_collectWithdrawFee` 的第一行就是 `if (withdrawFee.amount == 0 && ...) return;`（`:688-691`）。两项合起来意味着**这笔费用在 Hub 侧永不产生扣款**。

**攻击路径**

1. 任何持有 Hub 余额的 spender 提交一笔 Lighter 提现，`data` 中把 `usdcFee` 设为配置上限；
2. allocator 只销毁本金，`WithdrawFeePaid` 事件不触发；
3. 目标链执行，Lighter 从 depository 账户扣除该费用；
4. 攻击者拿回本金（提现给自己），重复第 1 步。

攻击者成本只有 gas 与等待时间，本金循环使用，费用由协议持续承担。上限受 `LIGHTER_VM_MAX_USDC_FEE` 约束（可配置），因此是持续失血而非一次性失窃；一旦 depository 账户余额被耗尽，受影响的是该链全部提现。

**PoC 结果（`test_poc/evm/test/Poc_LighterFee.t.sol`）**

- `test_payloadCarriesFeeButBuilderReportsZero`：解码待签 payload 得 `usdcFee == 5_000_000`，同时 `withdrawFee.amount == 0`，用例通过。
- `test_withdrawalChargesNoFeeOnHub`：提交后 Hub 余额只减少本金 100 USDC；`recordLogs` 抓取全部日志，`WithdrawFeePaid` 计数为 0，用例通过。
- `test_repeatableUnrecoveredOutflow`：连续三笔累计 15 USDC 由 depository 账户承担，Hub 侧累计扣款 0，用例通过。

**边界说明**

真实的 USDC 扣减发生在 Lighter 侧，本仓库不含该段代码。PoC 证明的是"Hub 侧永不为此记账"这一链上事实，累计已代付金额需要 Lighter 侧记录才能量化。

**修复建议**

1. `_buildTransferPayload` 返回时把 `usdcFee` 折算到费用币种的同一单位填入 `withdrawFee`，让 allocator 从请求方扣除等额；
2. 若不希望改变资金流，则在 allocator 侧对 Lighter 族增加一条"费用必须由请求方预付"的前置条件，拒绝 `withdrawFee == 0` 且 payload 内含非零费用的组合；
3. 给所有 builder 的 `withdrawFee` 增加测试约束：凡 payload 内部声明了费用，`withdrawFee` 必须非零。

---

### F-03 `MINT` 的 `hubTokenId` 缺少链上一致性校验

**严重性**：High
**位置**：`contracts/relay-chain/contracts/RelayInbox.sol:278-285`；对照 `contracts/relay-chain/contracts/RelayAllocator.sol:537`；派生规则 `contracts/relay-chain/contracts/Utils.sol:13-18`

**描述**

`MINT` 动作把 `hubTokenId` 当作参数直接交给 `HUB.mint`，链上不做任何推导或校验。提款侧则现算 `Utils.generateTokenId(chainId, currency)` 作为扣账键。二者之间没有任何等价性检查。

也就是说，**记账用传入值、扣账用推导值**。只要签名内容里的 id 与规范值不同，就会出现"铸入 A 桶、从 B 桶扣"（或铸入一个永远提不出的桶）。

**攻击路径**

前置条件是签名内容出错：oracle 侧的 id 计算逻辑缺陷、某条链的 chainId 字符串变更（大小写、分隔符）、或资产标识在升级中漂移。满足后：

1. 用户存款在源链成功，事件被观测；
2. oracle 签署的 `MINT` 带着一个非规范 `hubTokenId`；
3. Hub 记账成功，用户余额落在该桶；
4. 用户提款时，allocator 按规范 id 扣账，发现余额为 0——资金被锁在错误桶内，链上不会报错，也不会告警。

该缺陷不构成无权限攻击路径：签署正确的 id 时行为完全正常。它的性质是**主记账路径上缺失一条不变量**，且没有任何补偿控制。

**PoC 结果（`test_poc/evm/test/Poc_InboxTokenId.t.sol`）**

- `test_mintAcceptsArbitraryHubTokenId`：以 oracle 私钥对 `hubTokenId = keccak256("some-other-asset")` 的 MINT 签名，执行成功，该桶余额 1,000,000000，规范桶余额 0，用例通过。签名有效、角色检查通过、幂等键被消费，全链路无一处发现 id 不对。
- `test_mintWithCanonicalIdMatchesWithdrawalPath`：使用规范 id 时两侧一致，用例通过。

**修复建议**

1. 把 `MINT` 的接口改为 `(chainId, currency, amount, to)`，由链上推导 `hubTokenId`；这是根治方案，代价是 oracle 侧与 SDK 需要同步改动；
2. 兼容方案：保留现有字段，增加 `require(hubTokenId == Utils.generateTokenId(chainId, currency))`，并在同一笔执行内缓存推导结果；
3. 无论哪种方案，都应为 `MINT` 增加"桶必须已存在或由本笔首次创建"的显式语义，避免任意 id 进入总供应量。

---

### F-04 单一失效的幂等 source 停摆全部结算，且无摘除动作

**严重性**：High（可用性）
**位置**：`contracts/relay-chain/contracts/RelayInboxIdempotencyStore.sol:96-113`、`:54-60`、`:146-152`；`contracts/relay-chain/contracts/RelayInbox.sol:112`、`:199-203`、`:261-265`

**描述**

`isExecuted` 顺序遍历最多 5 个外部 source，循环体直接调用、没有 try/catch。任一 source revert，整个 `isExecuted` revert，进而使 `markExecuted` 与 `RelayInbox.execute` 全部失败。

`addSource` 只在注册时用 `isExecuted(bytes32(0))` 探一次健康度；source 之后的行为变化不再有任何校验。更关键的是 source 列表是 **add-only**：合约没有 `removeSource`，注释明确说明移除会让旧键重新"未执行"从而重开重放窗口（`:54-60`）。

由于 `RelayInbox.IDEMPOTENCY_STORE` 是 `immutable`（`RelayInbox.sol:112`），事故处置只能"部署新存储 → 部署新 Inbox → 迁移角色"，是一条小时级到天级的路径。

**攻击路径与触发条件**

不需要对手动作：任何一次外部依赖升级、合约自我销毁、或状态迁移导致历史 oracle 的 `isExecuted` 变为 revert，都会触发。触发后：

1. `execute` 在进入任何动作之前 revert，四类动作（MINT / BURN / TRANSFER / FAST_MINT）一并失效；
2. 源链存款继续被用户提交，但不会被记账；
3. 恢复后需要一次性补记，补记的正确性取决于链下 buffered 数据的完整性。

**PoC 结果（`test_poc/evm/test/Poc_IdempotencyStore.t.sol`）**

- `BrittleSource` 对 `bytes32(0)` 返回 false、对其它键 revert，成功通过注册探针；
- 注册后 `store.isExecuted(任意键)`、`store.markExecuted`、`RelayInbox.execute` 全部 revert（`source unavailable`）；
- 对照用例 `test_settlementWorksBeforeSource` 证明注册前一切正常。

**修复建议**

1. 在 `isExecuted` 的循环内加 try/catch，把调用失败视为"该 source 不可判定"，并按 fail-closed 处理：记录事件并保持拒绝，或按配置降级为"仅查本地存储"；
2. 引入 source 的版本化退役机制（例如 `sourceVersion` + 有效区间），替代当前的 add-only 语义，让退役既安全又可执行；
3. 把 `IDEMPOTENCY_STORE` 从 `immutable` 改为可治理替换（带 timelock），缩短事故恢复路径；
4. 为 `addSource` 增加"连续探针"与运行时健康检查，避免注册时刻健康、之后失效的情况。

---

### F-05 SVM 提款授权被限制为单把 ed25519 公钥

**严重性**：Medium（架构约束）
**位置**：`contracts/depository-svm/programs/relay-depository/src/lib.rs:945-998`、`:1101-1165`

**描述**

提款路径的验签实现要求：前一条指令必须是 `ed25519_program`，数据长度恰为 144 字节，`num_signatures == 1`、`pk_off == 16`、`sig_off == 48`、三个索引字段均为 `u16::MAX`，且数据内的公钥逐字节等于 `relay_depository.allocator`，消息逐字节等于请求哈希。

这种实现质量本身是正面的：格式被钉死，不存在"多塞签名"或"引用他人公钥"的空间。但它同时确定了一件事：**`allocator` 必须是一把存在对应私钥的 ed25519 公钥**。多签程序与其 PDA 都没有私钥，产不出这样的指令。因此 SVM 侧不存在链上多签的可能。

对照 EVM 侧：`RelayDepository` 的 `allocator` 走 solady `SignatureCheckerLib`，对合约签名者会调 `isValidSignature`，把 allocator 设成多签合约是可行路径。

**影响**

两个金库不在同一安全等级，而部署文档把它们并列为 "allocator"。SVM 金库为单一 `vault` PDA，按 mint 派生 ATA，覆盖该程序全部资产；一把私钥失守即全部失守。

**验证方式**

本机无 Rust 1.99.1 与 Anchor，本节为静态推演。判定逻辑与逐行引用见 `20-m2/svm-allocator-single-key.md` §2：多签执行的产物是 CPI 而非 `ed25519_program` 指令，而验签只接受后者，三条可能路径（程序地址、PDA、合约账户）都被同一条约束排除。

**修复建议**

1. 若需要与 EVM 侧对齐，改造验签入口：接受"由已注册的多签/路由程序通过 CPI 调用"作为授权，并在 depository 侧校验被调用程序 id 与账户约束，替代当前的 ed25519-only 约束；
2. 若维持单钥，则在运维层面明确该密钥的托管等级（HSM、离线签名、密钥轮换流程），并在文档中写明与 EVM 侧的等级差异；
3. 给 `set_allocator` 增加事件与两步确认，使换钥可观测（与 F-09 同源）。

---

### F-06 `tokenId` / 别名派生使用无语义边界的打包拼接

**严重性**：Medium
**位置**：`contracts/relay-chain/contracts/Utils.sol:13-18`（`generateTokenId`）、`:24-30`（`generateAddress`）；受影响的下游：`RelayAllocator.sol:537`、`:569`、`RelayPriceOracle.sol:785-789`、`RelayAmountRateLimiter` 的桶键

**描述**

`keccak256(abi.encodePacked(chainId, token))` 对"字符串 + 变长字节"不做长度前缀，`("ab", 0xcdef)` 与 `("abc", 0xef)` 产生相同打包字节、相同 tokenId。`generateAddress` 同理。

同一个 id 同时承担三种身份：Hub 余额的桶键、价格路由键、限额桶键。一次碰撞会把三条记录串到一起。

同一仓库内存在正确做法作为对照：`StorkFastAdapter.computeFeedId` 使用两个定宽 `uint16` 拼接（`:198-203`），`SignedPricingOracle` 把 chainId 与 currency 分别哈希后各自比较（`:147-153`）。

**影响与前置条件**

- 别名碰撞（`generateAddress`）需要走签名路径才能触发：本地 spender 的 `spenderChainId` 被强制为 `"relay"`，直接路径被堵住；经由 oracle 兜底签名时两个字段的长度都不受约束。
- tokenId 碰撞需要两个 `(chainId, currency)` 组合的拼接字节相同。攻击者通常不控制 chainId，因此现实可达性取决于是否存在"攻击者可指定 currency 字节"的链。

我把这一条定为 Medium 而非 High：缺陷本身确凿，但转为资金损失需要额外的构造条件，M2 未完成真实编码的枚举。

**修复建议**

1. 改为 `keccak256(abi.encode(chainId, token))`，或对两个字段分别哈希后再拼接；
2. 对 `chainId` 做长度上限与字符集校验，消除任意字节串进入拼接的可能；
3. 为 `generateTokenId` 增加一组已知向量测试，任何未来的拼接方式变更都必须过这组向量。

---

### F-07 burn 与放款无原子性，第三方 VM 的 nonce 可被抢占

**严重性**：Medium
**位置**：`contracts/relay-chain/contracts/RelayAllocator.sol:526-545`；`contracts/relay-chain/contracts/payload-builders/AtlasVmPayloadBuilder.sol:151-154`

**描述**

allocator 在写入 `payloads[hash]` 之后立即销毁 Hub 余额，此后没有任何链上对象能撤销这次销毁。目标链支付由签名者另行发起，链上没有 cancel、refund 或"待确认"状态。

失败形态有四种：已销毁但签名者拒签、已销毁但目标链执行 revert、已销毁但指令过期、一次销毁两次支付。前三种的补救只能用一笔新的提款补付，而补付与重复支付在链上不可区分，只能靠链下台账。

第四种的防线完全在目标链。EVM 侧靠 `callRequests[structHash]`（先置位后执行，失败回滚），SVM 侧靠 `used_request` PDA（`init` 语义），两处均核对为闭合。风险集中在第三方 VM：Atlas 的 gapless nonce 由请求方指定而 Hub 不预留，同一 nonce 可被另一笔交易先占用，一旦被非本意消耗，已签提现永久失效，而 Hub 侧已经销毁。

**验证方式**

EVM 与 SVM 两侧的原子性事实由代码结构直接确认；Atlas 一节为推演，目标链侧无本地实现，未做运行验证。

**修复建议**

1. 引入"提现状态"对象：销毁时记录 `pending`，目标链回执（或签名者确认）后转 `settled`，超时进入 `expired` 并允许治理补付且标注原因；
2. 对第三方 VM 的 nonce，由 Hub 侧在 `payloads[hash]` 写入时同时预留，避免请求方之间抢占；
3. 把"补付"做成有类型的动作（带原提现哈希），让链下台账可以对消。

---

### F-08 价格被压低时限额闸门的单窗口容量被放大

**严重性**：Medium（推演）
**位置**：`contracts/relay-chain/contracts/rate-limiters/RelayUsdRateLimiter.sol:308-326`；价格来源 `RelayPriceOracle.sol:117-133`、`:590-608`；`StorkFastAdapter.sol:46-56`

**描述**

限额按 USD 折算：`usdValue = amount × usdPrice / 10^currencyDecimals`，价格在分子。设真实价格 P 被压低到 P/k，同一 `amount` 记入的 `usdValue` 缩小 k 倍，在 `capacity` 不变的前提下，一个窗口内可搬运的真实价值放大 k 倍。

压价的可行面包括：该币种无价格路由或路由过期时回退到 `SignedPricingOracle`（回退价只校验币种、未过期、非零、签名归属，不校验 `publishTime` 与当前时间的关系）；Stork 用单把 ECDSA 私钥对整批资产共签；owner 修改路由中的 `currencyDecimals`。

**对 M2 的一处修正**

本报告不重复 M1 的"费用同时趋零"表述。精读确认 `RelayBpsFeeCalculator` 的费率是手续费币种的数量百分比，与价格无关；只有跨币种收费时价格才进入换算。因此压价放大的是限额闸门，不降低同币种手续费。

**验证方式**

算术推演。端到端复现需要把价格路由、限流器与 `Config` 拼成完整环境，并注入受控价格，工作量超过本轮范围。数值算例见 `20-m2/blast-radius.md` §三。

**修复建议**

1. 限额改用保守折算：取 `bid` 或对现价施加折扣系数，避免单点现价直接决定闸门容量；
2. 对同一资产的价格设置变化速率上限，任何单次更新超过阈值即拒绝或延迟生效；
3. 在回退路径上强制校验 `publishTime` 的上下界，并按资产维度限制回退价的使用范围。

---

### F-09 存管 `setAllocator` 静默生效；gateway 轮换不迁移存量余额

**严重性**：Low
**位置**：`contracts/depository-evm/src/RelayDepository.sol:97-102`；`contracts/depository-evm/src/RelayGatewayDepository.sol:162`、`:163-169`、`:205`

**描述**

两处 `setAllocator` 都只有赋值与零地址检查，没有 `emit`。owner 一次静默换钥即可完成资金接管权转移，链上事件面查不出发生过。

gateway 变体的注释直接写明 "existing Gateway funds remain owned by the previous allocator"，存款时 `depositFor(token, allocator, amount)` 用的是当时的 allocator。轮换只改变"以后归谁"，不迁移"现在已经记在谁名下"。

**PoC 结果（`test_poc/evm/test/Poc_SilentRotation.t.sol`、`Poc_GatewayRotation.t.sol`）**

- `test_setAllocatorEmitsNothing`：`recordLogs` 包住一次成功的换钥，日志条数为 0；
- `test_rotationIsSingleStepAndImmediate`：同一交易内完成，无接受步骤、无延时；
- `test_payloadBuilderRotationIsObservable`：对照组，Hub 侧 `setPayloadBuilder` 会发事件，两处信任根的可观测性不对等；
- `test_rotationLeavesExistingCreditsBehind`：把 Circle 的 GatewayWallet 常量地址用 mock 替换，换钥前存入 100 USDC 记在旧名下、换钥后再存 50 USDC 记在新名下，旧名下余额不动；
- `test_rotationEmitsNothing`：gateway 变体换钥同样零日志。

**影响**

若换钥动机是旧钥疑似泄露，链上能做的只有停止新增，旧余额的支配权仍在旧钥手里。由于换钥不发事件，事后从事件面还原不出"哪一刻换的、换给了谁"，只能靠 `allocator()` 的持续快照差分。

**修复建议**

1. 为两处 `setAllocator` 增加事件与两步确认（`Ownable2Step` 式）；
2. gateway 变体在换钥时显式记录"旧余额仍归旧钥"，并在链下台账中标出待迁移金额与迁移状态；
3. 若轮换是常态操作，考虑引入"多 allocator 并存 + 逐笔指定"的模型，避免单变量切换。

---

### F-10 router 的 bundle 地址未强制 canonical bump

**严重性**：Low
**位置**：`contracts/router-svm/programs/relay-router/src/lib.rs:815-820`、`:846-907`、`:986-1013`

**描述**

`require_bundle_address` 使用调用者提供的 bump 调用 `create_program_address` 并与传入地址比对，未与 `find_program_address` 的 canonical bump 比较。同一 `bundle_hash` 因此最多对应 255 个合法地址。

`release` 与 `settle` 之间通过 `has_release` 的 `release_bump == bump` 保持一致，单笔交易内部不会错配。资金落点由 allocator 签名中的 `request.recipient` 钉死，攻击者改变 bump 也改不了收款方。

**影响**

不构成资金路径，但削弱了"一个哈希对应一个地址"的假设：任何以哈希为键的链上监控、对账或"这笔结算是否发生过"的判断都会失准。

**修复建议**

改为 `Pubkey::find_program_address(&[BUNDLE_SEED, &bundle_hash], &crate::ID)` 并比对 bump，或在 handler 中显式断言 `bump == canonical_bump`。

---

### F-11 `pay_fill` 的减法安全性依赖编译器溢出检查

**严重性**：Informational
**位置**：`contracts/router-svm/programs/relay-router/src/lib.rs:1273` 起；构建配置见三个 crate 的 `Cargo.toml`

**描述**

`pay_fill` 中 `recipient.lamports() - before` 是普通减法。三个 crate 的 `[profile.release]` 都设置了 `overflow-checks = true`，因此下溢会 panic 并回滚，语义正确。

**风险**

任何为性能关闭该检查的构建改动，会把"下溢回滚"变成"静默取到接近 u64::MAX 的金额"，且因为发生在转账路径上，后果直接。

**建议**

在该减法处改用 `checked_sub` 并对失败显式返回错误，使正确性不再依赖全局编译配置；同时把 `overflow-checks = true` 写入 CI 校验项。

---

### F-12 `settle` 会清扫 bundle 地址上的残留 lamports

**严重性**：Informational
**位置**：`contracts/router-svm/programs/relay-router/src/lib.rs:322-333`

**描述**

`settle` 结束后若 bundle 地址仍有 lamports，会全额转给当时的 recipient（或 executor，视租金阈值而定）。bundle 地址是可被任何人转账的普通 PDA，误转的 SOL 会在下一次同哈希结算时被 sweep。

**建议**

在文档中标注 bundle 地址为一次性使用地址；若需要回收误转资金，另设带治理入口的 sweep 动作，而不是复用结算路径。

---

### F-13 `FAST_MINT` 可通过零地址限额器完全跳过限额

**严重性**：Informational
**位置**：`contracts/relay-chain/contracts/RelayInbox.sol:346`、`:360-374`

**描述**

`rateLimiter == address(0)` 时既不查 allowlist 也不调用 `consume`，代码注释明确说明这是"受信任 oracle 的逐笔决定"；`feeCalculator == address(0)` 同样跳过费用计算。

**判断**

这不是实现缺陷，是设计取舍。它的含义是：限额与费用是"防手滑"装置，不是"防作恶"装置。报告记录它，是为了避免读者把限额当成对 oracle 的约束。

---

### F-14 payload builder 同时决定执行载荷与待签摘要

**严重性**：Informational
**位置**：`contracts/relay-chain/contracts/RelayAllocator.sol:517-560`

**描述**

`buildPayload` 与 `hashesToSign` 由同一合约实现，allocator 只校验"payload 非空、哈希非空"，不校验二者一致性，也不记录 builder 身份。替换 builder 后旧摘要依然有效，且历史摘要的归属在链上判不出。

**建议**

在 `PayloadBuilt` 事件中记录 builder 地址与 `curve()`；对每个新注册的 builder 强制跑一组"payload ↔ 摘要"一致性测试向量；把 builder 视为信任根管理，替换动作纳入治理流程。

---

## 7. 已验证但不构成漏洞的结论

以下三处经实测或逐行确认后排除，记录在此避免重复排查：

1. **`ERC20View` 绕过 allowance**：`RelayHub.transferFrom` 在 `msg.sender == erc20Views[id]` 时确实跳过 allowance（`RelayHub.sol:264-272`），但门面自身在 `ERC20View.sol:206-223` 做了等价校验，且门面与 tokenId 一一对应。
2. **`executeMultiple` 的 try/catch 吞错**：失败发生在自调用的子上下文，整段回滚，幂等键不被消费。
3. **提款请求的重入**：`buildPayload` 是 `view`，编译器用 `staticcall`，被调合约在其中写不了状态；`RelayExecutor.execute` 另有 `nonReentrant`。

SVM 侧另有两处正向确认：`used_request` PDA 以整请求哈希为 seed 且 `init`，重放保护闭合；`execute_transfer_routed` 用 `get_stack_height()` 限制只接受 router 的顶层指令，与 depository 侧的栈高检查互相印证。

## 8. 附录

### 8.1 工具链

| 工具 | 版本 |
|---|---|
| Foundry（forge/cast/anvil） | 1.10.1 |
| solc | 0.8.28（EVM `cancun`） |
| OpenZeppelin Contracts | 5.3.0 |
| solady | `acd959a`（与仓库 `foundry.toml` 声明的 rev 一致） |
| Git | 2.56.1 |
| Node.js | v22.22.3 |
| 操作系统 | Windows NT 10.0.19041 |

SVM 侧本机无 `cargo`、`rustc`、`solana`、`anchor`，相关结论全部为静态推演。

### 8.2 测试环境与复现

PoC 工程位于 `test_poc/evm/`，被测源码通过 remapping 只读引用，未复制或修改仓库文件。

```powershell
cd test_poc\evm
forge test
# Ran 6 test suites — 15 tests passed, 0 failed, 0 skipped
```

| 用例文件 | 覆盖 | 用例数 |
|---|---|---|
| `Poc_ResolverSweep.t.sol` | F-01 | 3 |
| `Poc_LighterFee.t.sol` | F-02 | 3 |
| `Poc_InboxTokenId.t.sol` | F-03 | 2 |
| `Poc_IdempotencyStore.t.sol` | F-04 | 2 |
| `Poc_SilentRotation.t.sol` | F-09（Hub 侧对照） | 3 |
| `Poc_GatewayRotation.t.sol` | F-09（gateway 侧） | 2 |

完整输出见 `20-m2/raw/poc-run.log`。

### 8.3 局限

1. 生产风控参数（`capacity`、`ratePerSecond`、`maxAgeSeconds`、`perOrderCap`、`feeBps`）与多签构成未提供，报告按最坏情况推演，未据此调整定级。
2. 链下仓库 `relay-protocol-oracle` 不在范围内，`idempotencyKey` 的生成逻辑与存款去重键只能以假设形式表述（H1/H2/H3）。
3. 第三方 VM（Atlas、Lighter、XRP、Hedera、TON、Bitcoin）的目标链实现不在范围内，相关判断基于 Hub 侧 builder 代码。
4. `docs/audits` 下三份历史报告未打开，本报告的结论独立于既有审计结论。

### 8.4 免责声明

本报告基于 `v0.0.8` 快照的静态阅读与本地复现，覆盖范围以第 2 节为准。审计不构成对代码正确性的保证，也不覆盖部署配置、密钥管理与运营流程。报告中标注为"推演"的结论未经运行验证，采纳前应独立确认。目标仓库在审计期间未发生任何写入，所有产物位于审计工作台目录内。
