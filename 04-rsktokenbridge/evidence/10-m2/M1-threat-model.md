# M1 · 威胁建模

基线 `29f0ac0`。方法：STRIDE 分类 + 信任边界穿越（对应 `M1-architecture.md` 第 5 节的 B0–B5）+ 资产/角色映射（`M1-assets-roles.md`）。
本文件只做**假说与排序**，不含任何利用代码；验证手段统一在 `test/M1-test-matrix.md` 登记。

## 1. STRIDE 总表

| 攻击面 | S 仿冒 | T 篡改 | R 抵赖 | I 泄露 | D 拒绝服务 | E 提权 | 主要资产 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| S1 跨链消息伪造/重放 | 高 | 高 | 中 | — | 中 | — | A4 A5 |
| S2 联邦者合谋/密钥泄露 | 高 | 高 | 中 | 中 | 中 | 高 | A1 A3 A4 |
| S3 升级与治理单点 | 中 | 高 | 中 | — | 中 | 高 | A6 A1 A3 |
| S4 ERC777 钩子与代币伪事件 | 高 | 高 | — | — | 中 | — | A1 A3 A4 |
| S5 精度/取整/费率一致性 | — | 高 | — | — | 低 | — | A1 A3 A7 |
| S6 最终性与确认深度 | 高 | 高 | 中 | — | 中 | — | A4 |
| S7 领取归属与竞速 | 高 | 中 | 中 | — | 中 | — | A1 A3 |
| S8 限额与控制面不对称 | — | 中 | — | — | 高 | 中 | A1 A8 A9 |
| S9 侧链代币铸造权与映射 | 中 | 高 | — | — | 低 | 高 | A3 A6 |

## 2. 攻击面详述

### S1 跨链消息伪造与重放

- 模块锚点：`Bridge.sol:171-231`（acceptTransfer）、`:384-418`（_claim）、`:629-649`（数据哈希）、`:108-115`（`initDomainSeparator` 公开可调）、`Federation.sol:155-242`（vote）、`:303-327`（交易 ID）、`Federation.sol:113-117`（legacy 与 multichain 双键计数）
- 边界：B3 → B4 → B2
- 假说
  1. `transactionsDataHashes[txHash]` 以**交易哈希为唯一键**做「只能接受一次」判定（`Bridge.sol:193`）。同一笔源链交易若存在多个合法解释（不同 `to`/`amount`/`logIndex`），先到者绑定，后者永久不可接受 —— 若投票参数被恶意成员带偏，可造成**合法领取被永久顶掉**。
  2. `Federation.validateTransaction` 同时接受 legacy 5/7 字段键与 multichain 键的票（`:113-117`）。升级路径上若存在同 legacy 键、不同 chainId 的旧票，可能出现**跨版本票复用**。
  3. `initDomainSeparator()` 无权限、随时可重算域分隔符（`:108`）。正常链上幂等；但在**同 chainid 的分叉链**部署同地址合约时，`claimGasless` 签名可跨分叉重放（`nonces[to]` 各自独立计数，不构成双花防护）。
  4. `checkChainId` 只校验 `> 0`（`:233`），`crossTokens` 也不限制目标链是否真实存在（`:575-578`）—— 打错链 ID 的入金永久锁死。
- 影响：A4 记账被顶掉/复用；极端情形下 A1 资金重复释放
- 初步评级：高（假设 1、2）
- 验证路线：`_holds_`（I1/I2 形式化「一笔源链事件至多一次兑付、且与投票参数一致」）+ 静态比对 v3/v4 哈希字段顺序

### S2 联邦者合谋与密钥泄露

- 模块锚点：`Federation.sol:108-129`（阈值）、`:329-354`（成员增删）、`:369-373`（改 required）、`deploy/07`（成员名单与 required）
- 边界：B3 → B4
- 假说
  1. 有效门槛 = `max(required, n/2+1)`。主网 5 成员 ⇒ 3 票即可放行任意 `acceptTransfer` 参数（含收款人、金额、来源链）。**没有任何链上证据要求投票参数与源链事件一致**（无轻客户端、无 SPV 证明）。
  2. `removeMember` 允许成员数与 `required` 同步收缩到 2（`:343`），治理可退化为 2-of-2，单点风险上升。
  3. `changeRequirement` 只要求 `>= 2`（`:370`），不要求接近多数；有效门槛仍由多数规则兜底，但读配置者容易误判。
- 影响：A1/A3 直接清空；A4 任意伪造
- 初步评级：高（结构性）
- 验证路线：`_holds_`（I6：无 3 票不可写账）+ 治理参数静态审查

### S3 升级与治理单点

- 模块锚点：`ProxyAdmin.upgradeTo/upgradeAndCall`、`TransparentUpgradeableProxy.beforeFallback`、`MultiSigWallet.sol:189-263`、`deploy/02_deploy_proxyAdmin.js`
- 边界：B5
- 假说
  1. 升级无时间锁、无公告期：多签达成即替换实现，全部不变式瞬间失效。
  2. `MultiSigWallet.executeTransaction` 要求「调用者本身是 owner 且已确认」（`:224-228`），注释却写「anyone can execute」—— 接口语义与注释不一致，集成方容易误判执行前提。
  3. `external_call` 以 `sub(gas(), 34710)` 直接算转发 gas（`:250`），未采用 63/64 规则；gas 紧张时目标调用的失败原因可能被误读为业务回滚。
  4. v3 → v4 把 `DOMAIN_SEPARATOR()` 改名 `domainSeparator()`，外部监控脚本若按旧名读取会静默失败。
- 影响：A6 全系统接管；监控盲区
- 初步评级：中高
- 验证路线：静态审查 + `_holds_`（I8：升级后阈值与映射不被隐式削弱）

### S4 ERC777 钩子滥用与白名单代币伪事件

- 模块锚点：`Bridge.sol:549-567`（tokensReceived）、`:558`（`operator == address(this)` 早退）、`ERC777._callTokensReceived`（`zeppelin/token/ERC777/ERC777.sol:463-480`）、`SideToken.transferAndCall`（`:63-72`）
- 边界：B1 → B2
- 假说
  1. `tokensReceived` 只校验「`to` 是本合约」+「调用者登记为 ERC777」，**不校验代币是否真的发生了转账**。白名单内的任意 ERC777 合约都能直接调用它，凭空产生 `Cross` 事件与侧链铸币。信任被前移到「代币合约不作恶」（T5）。
  2. `from` 作为事件里的发送方语义直接采信（`:566`）；`from` 是合约时强制要求 64 字节 userData（`:563`），但 EOAs 可用 32 字节让 `receiver = from`（`:564`）—— 语义分歧点，是后续「谁有权 claim」判定的输入。
  3. `operator == address(this)` 早退（`:558`）是唯一阻止 `receiveTokensTo` 在 ERC777 路径上重复记账的机制；任何让 `operator != Bridge` 的调用路径都可能成环。
  4. `SideToken.transferAndCall` 无条件调用 `IERC677Receiver(recipient).onTokenTransfer`（`:70`），对 EOA 调用会静默成功；对未实现该接口的合约（含 Bridge 本身）会整笔回滚。
- 影响：A3 无抵押通胀；A1 记账与实际余额脱钩
- 初步评级：中高（需白名单前提）
- 验证路线：`_poc_`（伪事件铸币的最小触发）+ `_holds_`（I5：资产移动只能走唯一路径）

### S5 精度、取整与费率的会计一致性

- 模块锚点：`Bridge.sol:580-626`（fee 与 modulo 重分配）、`:499`（除以 `10^(18-decimals)`）、`:480-482`（乘 `granularity`）、`LibUtils.sol:8-28`
- 边界：B2 内部一致性
- 假说
  1. 入金侧把手续费的**取整余数并入 fee**（`:596-598`：`fee += modulo; amountMinusFees -= modulo`），而出金侧用整数除法截断（`:499`）。两侧舍入方向不同，长期累积可能形成「铸造量 > 锁定量」的细微缺口或反之。
  2. `_amount.div(10**(18-decimals))` 在 `amount < 10^(18-decimals)` 时得 0，但 `claimed` 仍置真（`:405`）—— 极小额的合法领取会**静默丢币**。
  3. `decimals > 18` 时 `18 - decimals` 下溢回滚（`:499`、`:585`），该类代币的入金/出金整笔不可用。
  4. `LibUtils.getDecimals` 把返回值强转 `uint8`（`:19`），非标准返回（如返回 `uint256` 超大值）会被截断后按错误精度换算。
  5. 费率上限于 `feePercentageDivider/10`（即 10%，`:652`），但 `fee` 在侧链代币分支还会叠加 modulo，实际抽成可能高于名义费率。
- 影响：A1/A3 会计缺口；A7 费率归属偏差
- 初步评级：中高（可量化）
- 验证路线：`_holds_`（I1 + I2 的算术版：`Σ锁定 ≥ Σ释放`，按币种与精度归一）+ `_poc_`（截断致零领取）

### S6 最终性与确认深度

- 模块锚点：`AllowTokensV1.sol:193-219`（确认数三档配置）、`Bridge.sol:171-231`（acceptTransfer 全文无确认数校验）、`Federation.sol:155-242`（投票无区块高度约束）
- 边界：B3 → B4
- 假说
  1. `AllowTokens.getConfirmations()` 在整个合约层**没有任何调用者**（全仓检索仅定义与事件）。确认深度完全由链下联邦者自律，链上无法强制执行。
  2. `blockHash` 仅作为哈希材料被记录（`Bridge.sol:195-211`），不校验其是否属于源链、是否是规范链。源链 reorg 后，已记账的 `AcceptedCrossTransfer` 不会被撤销。
  3. 同一笔源链交易被 reorg 到不同区块后，`blockHash` 改变 ⇒ 数据哈希改变 ⇒ 但 `transactionsDataHashes[txHash]` 已占用（`:193`），形成**永久不可领取的记账**。
- 影响：A4 记账与源链事实脱钩；用户资产被锁
- 初步评级：中（可控但不可逆）
- 验证路线：静态证明「无调用者」+ `_holds_`（I3-ish：记账必须可被源链事实唯一解释）

### S7 领取归属与竞速

- 模块锚点：`Bridge.sol:299-318`（claim / claimFallback）、`:320-342`（getDigest 与 nonce）、`:345-366`（claimGasless）、`:189`（`_to != NULL_ADDRESS`）
- 边界：B1 → B2
- 假说
  1. `claimFallback` 要求调用者是 `senderAddresses[txHash]`，但领取对象被硬编码为 `_msgSender()`（`:313`）：**发送方可在收款人领取前把额度改领给自己**，收款人无法阻止。是否属设计意图需业务确认；若不属，即为资金归属缺陷。
  2. `getDigest` 在计算摘要时执行 `nonces[_claimData.to]++`（`:337`），nonce 归属「收款人」而非「签名者」；若后续引入合约账户签名（EIP-1271，仓库已有接口文件），nonce 语义会出现歧义。
  3. 入金侧不校验 `to != address(0)`（`crossTokens` 全文无零地址检查），而出金侧 `acceptTransfer` 校验（`:189`）。带 `to=0` 的入金会被联邦者拒绝记账，资产**永久停滞**在桥内。
  4. `claim` 无 `whenNotPaused`（`:299`），暂停期间仍可领取 —— 应急响应的作用范围需在文档中明确。
- 影响：A1/A3 归属错位；用户资产锁定
- 初步评级：中高（假说 1、3）
- 验证路线：`_poc_`（发送方改领）+ `_holds_`（I7：入金方与领取方的关系必须由业务语义定义并被强制）

### S8 限额与控制面不对称

- 模块锚点：`AllowTokensV1.sol:77-114`（限额仅用于入金）、`Bridge.sol:261` 与 `:589`（`allowTokens` 全部调用点）、`Bridge.sol:576`（`whenNotUpgrading whenNotPaused`）
- 边界：B2 控制面
- 假说
  1. 白名单与限额**只约束入金**。一旦联邦者被攻破，出金没有任何链上刹车（无出金限额、无单笔上限、无速率限制）。
  2. `updateTokenTransfer` 的日限额以「首笔之后的滚动 24h」重置（`:103-107`），不是自然日；跨窗口的连续入金可绕过直觉上的「每日上限」预期。
  3. `pause` 只挡 `crossTokens` 与 `acceptTransfer`；`claim`、`claimFallback`、`claimGasless` 不受影响（`Bridge.sol:299/309/345` 无修饰符）。
- 影响：A1 单次可被全额抽走；A8/A9 控制面误判
- 初步评级：中
- 验证路线：静态（证明限额不可达出金路径）+ `_holds_`（I4：限额约束的是累计量且覆盖两个方向，或以文档形式明确单向性）

### S9 侧链代币铸造权与映射

- 模块锚点：`SideToken.sol:41-55`（onlyMinter）、`SideTokenFactory.sol:10-15`（onlyPrimary）、`Bridge.sol:137-155`（映射写入）、`:237-264`（创建流程）
- 边界：B2 → A3
- 假说
  1. `minter` 在构造时固定为工厂的 `primary`（`SideToken.sol:27`、`SideTokenFactory.sol:12`），不可迁移；一旦工厂 primary 指向变更（`transferPrimary` 由 primary 自己发起），历史代币的 mint 权仍留在旧地址。
  2. `setSideTokenByOriginalAddressByChain` / `setOriginalTokenBySideTokenByChain` 是 owner 直写（`:137`、`:153`），映射可被改成让某代币走「释放」分支 —— 配合恶意代币即可把 A1 抽走（治理面，但**无二次确认、无事件外的可审计中间态**）。
  3. `_createSideToken` 用 `sideTokenByOriginalToken()` 判重（`:247`），该函数在 v4 会回退到 `deprecatedMappedTokens`（`:126-135`），历史映射与新映射混用时可能出现「已存在/不存在」判定不一致。
- 影响：A3 铸造权错位；A1 被释放分支抽走
- 初步评级：中
- 验证路线：`_holds_`（I9/I10：映射与铸造权单调、且与源链锁定量对应）

## 3. 攻击面—信任边界—资产 映射

```mermaid
graph LR
    S1[S1 消息伪造/重放] --> B3
    S2[S2 联邦者合谋] --> B4
    S3[S3 升级治理单点] --> B5
    S4[S4 ERC777 伪事件] --> B1
    S5[S5 精度与费率] --> B2
    S6[S6 最终性] --> B3
    S7[S7 领取归属] --> B1
    S8[S8 限额不对称] --> B2
    S9[S9 铸造权与映射] --> B2
    B1 --> A1
    B2 --> A1
    B2 --> A3
    B4 --> A4
    B5 --> A6
```

## 4. 污染源对威胁建模的影响（自查）

| 污染源 | 可能引入的偏差 | 已采取措施 |
| --- | --- | --- |
| P1 `bridge/flatten/*.sol` | 用旧快照的行号定位，导致结论错位 | 全文行号只取自 `bridge/contracts/`，并在文档中声明 |
| P4 `bridge/test/*.js` 自带用例 | 用例断言「已覆盖」形成错觉，掩盖假设 1（claimFallback 语义）类设计分歧 | 本文件的假说全部由源码本身推导，未引用自带用例结论 |
| P5 `bridge/slither.db.json` | 先验把注意力锁在历史 detector 命中点上 | 未读取；攻击面按边界划分独立生成 |
| P3 `bridge/deployments/**` | 历史地址与配置被当成本次事实 | 只使用网络名与角色，不引用地址 |

## 5. 排除项（本轮不成立，留档备查）

| 编号 | 假说 | 排除依据 |
| --- | --- | --- |
| X1 | 代理可被重复初始化 | `Initializable` 使用 `initializing` 标志位（`zeppelin/upgradable/Initializable.sol:29-43`），嵌套初始化合法但顶层只能一次 |
| X2 | 代理管理员可穿透到实现函数 | `TransparentUpgradeableProxy._beforeFallback` 拒绝 admin 走 fallback（`.../TransparentUpgradeableProxy.sol:150-153`） |
| X3 | 原生币可被任意地址打入并窃取 | `receive()` 只接受 `wrappedCurrency` 的转账（`Bridge.sol:99-102`） |
| X4 | 领取可重入 | `_claim` 带 `nonReentrant`（`Bridge.sol:389`），且 `claimed` 先写后转 |
| X5 | gasless 领取可被第三方改参数 | 摘要覆盖 `to/amount/txHash/originChainId/relayer/fee/nonce/deadline`（`Bridge.sol:326-341`） |

---

审计员 · 2026-12-05
