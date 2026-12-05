# M1 · 架构与数据流

基线：`29f0ac0f93a9bb49e90d7cebae614e1236864fec`（`master`，`v3.0.1-Pre`）
范围：`bridge/contracts/**`（84 个 `.sol`，其中业务合约 8 个模块，第三方 `zeppelin/` 41 个文件）
性质：静态测绘，未编译、未运行、未构造任何攻击输入。

## 1. 系统定位

RSK ↔ ETH 双边代币桥：源链锁定资产并发出 `Cross` 事件，链下联邦者（federator）观察事件后到目标链投票，投票达到阈值即由 `Federation` 调 `Bridge.acceptTransfer` 记账，收款方再调用 `claim` 领取（铸造侧链代币 或 释放锁定资产）。

v4（`Bridge.version() = "v4"`）在 v2/v3 的单对链模型上扩展为**多链模型**：所有身份哈希都追加 `originChainId` 与 `destinationChainId`。

## 2. 模块清单

| 模块 | 文件 | 行数 | 职责 | 可升级 |
| --- | --- | --- | --- | --- |
| Bridge（业务核心） | `bridge/contracts/Bridge/Bridge.sol` | 702 | 入金 `crossTokens`、跨链记账 `acceptTransfer`、出金 `_claim*`、代币映射、费率、暂停 | 是（`BridgeProxy` + `ProxyAdmin`） |
| Federation（验证者集合） | `bridge/contracts/Federation/Federation.sol` | 397 | 成员集合、投票、阈值判定、达到阈值后回调 Bridge | 是（`FederationProxy`） |
| FederationV2（legacy） | `bridge/contracts/Federation/FederationV2.sol` | 265 | 单链对时代的投票实现，7 字段交易 ID | 是（历史实现） |
| BridgeV3（legacy） | `bridge/contracts/Bridge/BridgeV3.sol` | 503 | v4 之前部署的实现，单链对记账 | 是（历史实现） |
| AllowTokens | `bridge/contracts/AllowTokens/AllowTokensV1.sol` | 221 | 代币白名单、按类型的最小/最大/日限额、确认数配置 | 是（`AllowTokensProxy`） |
| MultiSigWallet | `bridge/contracts/MultiSigWallet.sol` | 396 | Gnosis 风格 N-of-M 多签，治理执行体 | 否（不可升级） |
| ProxyAdmin | `zeppelin/upgradable/proxy/ProxyAdmin.sol` | 74 | 代理管理员，`upgrade` / `upgradeAndCall` | 否 |
| SideToken / SideTokenFactory | `SideToken/SideToken.sol`、`SideTokenFactory/SideTokenFactory.sol` | 99 / 18 | 目标链代币（ERC777 + permit + ERC677 兼容）与工厂 | 否（每币一实例） |
| 库 | `lib/LibEIP712.sol`、`lib/LibUtils.sol` | 99 / 70 | EIP-712 域/消息哈希、精度与字节解析 | — |
| 代理壳 | `Proxies.sol` | 21 | 三个 `TransparentUpgradeableProxy` 子类 | — |

## 3. 部署与权限接线（依据 `bridge/deploy/*.js`）

```
MultiSigWallet (N-of-M)                    ← 治理根
   ├─ owner → ProxyAdmin                   (02_deploy_proxyAdmin.js: 部署后 transferOwnership 给多签)
   ├─ owner → BridgeProxy / AllowTokensProxy / FederationProxy 的实现合约 owner 字段
   └─ owner → AllowTokensProxy.owner()
ProxyAdmin (owner = MultiSig)
   ├─ admin → BridgeProxy        ──delegatecall──> Bridge (v4)
   ├─ admin → AllowTokensProxy   ──delegatecall──> AllowTokensV1
   └─ admin → FederationProxy    ──delegatecall──> Federation (v3)
AllowTokensV1.primary()   = BridgeProxy    (09 脚本 initialize 传入)
SideTokenFactoryV1.primary() = BridgeProxy (11 脚本 transferPrimary)
Bridge.federation         = FederationProxy (12 脚本 经多签 changeFederation)
Bridge.allowTokens        = AllowTokensProxy (13 脚本 经多签 changeAllowTokens)
SideToken.minter          = 创建它的 SideTokenFactory 的 primary（即 BridgeProxy）
```

要点：**升级权限与资金权限最终收敛到同一个多签**。多签一旦被攻破，等价于桥被完全接管（可直接 `upgradeAndCall` 换成任意实现）。

## 4. 数据流

### 4.1 入金（源链锁定 / 销毁）

三条入口殊途同归到 `crossTokens`：

| 入口 | 适用 | 位置 |
| --- | --- | --- |
| `receiveTokensTo(chainId, token, to, amount)` | ERC20（先 `approve`） | `Bridge.sol:521` |
| `depositTo(chainId, to)` | 原生币（先 `WRBTC.deposit`） | `Bridge.sol:531` |
| `tokensReceived(...)` | ERC777 钩子（`send` / `transfer` 触发） | `Bridge.sol:549` |

```mermaid
sequenceDiagram
    autonumber
    participant U as 用户(EOA/合约)
    participant T as 代币(WBTC/RIF/侧链币)
    participant B as Bridge(v4, 代理后)
    participant A as AllowTokens
    participant F as 联邦者(链下)
    participant FD as Federation
    participant S as SideToken(目标链)

    U->>T: approve / send / transfer 到 Bridge
    T-->>B: tokensReceived(operator, from, to, amount, userData)
    Note over B: operator==address(this) 时直接 return<br/>避免自调用成环 (Bridge.sol:558)
    B->>B: crossTokens(token, from, to, amount, userData, destChainId)
    B->>A: updateTokenTransfer(token, 18位归一化金额)  (Bridge.sol:589)
    A-->>B: 校验白名单 + min/max/daily，累加 spentToday
    alt 来源是侧链代币(可回铸)
        B->>T: burn(amountMinusFees)  (Bridge.sol:599)
    end
    B->>B: fee = amount*feePercentage/10000
    B->>U: 若有手续费，safeTransfer(owner(), fee)  (Bridge.sol:624)
    B-->>F: emit Cross(token, to, destChainId, from, originChainId, amountMinusFees, userData)
    F->>FD: voteTransaction(...) × 多成员
    FD->>B: acceptTransfer(...) 达到阈值后  (Federation.sol:244)
    B-->>B: transactionsDataHashes[txHash] / originalTokenAddresses / senderAddresses 落账
    B-->>F: emit AcceptedCrossTransfer
    U->>B: claim(ClaimData) 或 claimGasless(...) 或 claimFallback
    B->>S: mint(receiver, amount-fee) 或 释放锁定资产  (Bridge.sol:483/509)
```

### 4.2 出金（目标链铸造 / 释放）

`claim` → `_claim`（`Bridge.sol:384`）→ 数据哈希比对（`:403`）→ 防重（`:404-405`）→ `_claimCross`（`:443`）二选一：

| 分支 | 判据 | 动作 |
| --- | --- | --- |
| 回铸侧链代币 | `knownToken(originChainId, token) == false` 且存在映射 | `ISideToken.mint(receiver, amount*granularity - fee)` |
| 释放原生资产 | `knownToken(originChainId, token) == true` | ERC20 `safeTransfer`，或 `WRBTC.withdraw` + 原生转账 |

### 4.3 验证者投票

```mermaid
graph LR
    E[源链 Cross 事件] -->|链下监听| O[Federator 节点]
    O -->|voteTransaction| FD[Federation]
    FD -->|计数| C{votes >= max(required, members/2+1)}
    C -->|否| W[等待更多票]
    C -->|是| P[processed[id]=true]
    P -->|acceptTransfer| B[Bridge]
    B -->|Already accepted 防重| R[落账]
```

## 5. 信任边界

```
┌──────────────────────────────────────────────────────────────────────────┐
│ B0 链下世界                                                              │
│   用户钱包 / dApp / 中继者                                                │
└───────────────┬──────────────────────────────────────────────────────────┘
                │ (1) 代币转入 + 参数(userData, destChainId, to)
┌───────────────▼──────────────────────────────────────────────────────────┐
│ B1 源链：用户输入边界（不可信参数）                                       │
│   receiveTokensTo / depositTo / tokensReceived                            │
│   校验：token 白名单(B2)、dest != 本链、金额限额、userData 长度            │
└───────────────┬──────────────────────────────────────────────────────────┘
                │ (2) Cross 事件（链上承诺：token, to, amount, ids）
┌───────────────▼──────────────────────────────────────────────────────────┐
│ B2 托管与记账边界（Bridge 内部状态）                                      │
│   锁定资产 / 侧链代币供应 / transactionsDataHashes / claimed              │
│   约束来源：AllowTokens（仅入金侧限额）、映射表、费率                     │
└───────────────┬──────────────────────────────────────────────────────────┘
                │ (3) 事件被链下读取（无链上证明，纯信任联邦者）
┌───────────────▼──────────────────────────────────────────────────────────┐
│ B3 链下共识边界（最大信任缺口）                                           │
│   Federator 节点：监听、去重、等确认数、构造投票参数                       │
│   链上不校验确认深度：AllowTokens.getConfirmations() 从未被 Bridge/Fed 调用 │
└───────────────┬──────────────────────────────────────────────────────────┘
                │ (4) voteTransaction（成员身份 + 参数任意）
┌───────────────▼──────────────────────────────────────────────────────────┐
│ B4 验证者集合边界（Federation）                                           │
│   阈值 = max(required, members/2+1)；成员由 owner(多签) 增删              │
│   processed[id] 防重复；不校验 blockHash 是否属于源链（无轻客户端）        │
└───────────────┬──────────────────────────────────────────────────────────┘
                │ (5) acceptTransfer（仅 federation 可调）
┌───────────────▼──────────────────────────────────────────────────────────┐
│ B5 治理与升级边界（MultiSig → ProxyAdmin → 三个代理）                     │
│   无时间锁、无延迟执行；owner 可改费率/映射/白名单/暂停/联邦者地址         │
└──────────────────────────────────────────────────────────────────────────┘
```

## 6. 关键不可变式（供 M2 使用）

| 编号 | 事实 | 锚点 |
| --- | --- | --- |
| F1 | 一个 `transactionHash` 只能被 `acceptTransfer` 接受一次 | `Bridge.sol:193` |
| F2 | 领取必须与联邦者确认的数据哈希逐字节一致 | `Bridge.sol:403` |
| F3 | 每个数据哈希只能领取一次 | `Bridge.sol:404-405` |
| F4 | 只有 `federation` 地址能写入跨链记账 | `Bridge.sol:182` |
| F5 | 入金侧受白名单与限额约束 | `Bridge.sol:589`、`AllowTokensV1.sol:97` |
| F6 | 出金侧**不受**白名单/限额约束（`allowTokens` 仅在 `:261`、`:589` 被调用） | `Bridge.sol` 全文检索 |
| F7 | 阈值 = max(required, ⌊n/2⌋+1) | `Federation.sol:119`、`:127` |
| F8 | 入金与出金的精度换算互为逆运算（除以/乘以 `10^(18-decimals)`） | `Bridge.sol:499`、`:585` |
| F9 | 原生币只能由 `wrappedCurrency` 打入 Bridge | `Bridge.sol:99-102` |

## 7. 升级兼容性观察（供 M2 深入）

| 项 | v3 | v4 | 影响 |
| --- | --- | --- | --- |
| 存储顺序 | `federation, feePercentage, symbolPrefix, DOMAIN_SEPARATOR, _deprecatedSpentToday, …` | 顺序不变，仅改名为 `deprecatedSymbolPrefix` / `domainSeparator` | 布局兼容，但**大小写变更导致外部读取函数名变化**（`DOMAIN_SEPARATOR()` → `domainSeparator()`） |
| `CLAIM_TYPEHASH` | `0xf18ceda3…` | `0xaf3ac34f…`（追加 `originChainId`） | v3 期的 gasless 签名在 v4 无法重放（正向） |
| 交易 ID | 5 字段 | 7 字段（+两个 chainId） | 旧 `votes` 以 legacy 5/7 字段键保存在同一 `mapping`，`Federation.sol:113-117` 同时读两套键 |
| 升级栅栏 | `isUpgrading` 只挡入金 | 同 | 升级窗口内 `claim`/`acceptTransfer` 仍可执行 |

## 8. 与污染源的隔离说明

1. `bridge/flatten/*.sol` 为旧快照，本文件所有行号仅指向 `bridge/contracts/`。
2. `bridge/deployments/**/solcInputs/` 未参与测绘。
3. `bridge/slither.db.json` 未读取，本文件的攻击面不来自任何历史扫描结果。

---

审计员 · 2026-12-05
