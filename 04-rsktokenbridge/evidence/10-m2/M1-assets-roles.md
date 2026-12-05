# M1 · 资产与角色

基线 `29f0ac0`。所有链上地址在本文档中占位符化，不对应任何真实地址。

## 1. 核心资产

| 编号 | 资产 | 存放位置 | 规模特征 | 失效后果 |
| --- | --- | --- | --- | --- |
| A1 | 锁定的原生链代币 | `BridgeProxy` 合约余额（ERC20） | 按币种累计，等于「已入金 − 已释放」 | 直接资金损失 |
| A2 | 包装原生币（WRBTC/WETH 形态） | `BridgeProxy` 持有的 `wrappedCurrency` 余额 + 合约原生币余额 | 与 A1 部分重叠 | 释放路径失败或超额提取 |
| A3 | 侧链代币的铸造权 | `SideToken.minter`（唯一）→ 由 `SideTokenFactory.primary()` 决定 | 每币一份，供应量完全由桥决定 | 无抵押通胀，等价于凭空印钞 |
| A4 | 跨链凭证（记账状态） | `Bridge.transactionsDataHashes` / `originalTokenAddresses` / `senderAddresses` / `claimed` | 每条跨链交易一份 | 伪造/重放导致双花 |
| A5 | 投票状态 | `Federation.votes` / `processed` | 每笔交易每成员一位 | 阈值绕过 |
| A6 | 治理与升级权限 | `ProxyAdmin.owner` → `MultiSigWallet`；各实现合约的 `owner()` | 单点 | 全系统接管 |
| A7 | 费率收入账户 | `Bridge.owner()`（即多签）收取 `fee` | 按笔累计 | 收益错配（非致命） |
| A8 | 限额与白名单配置 | `AllowTokens.allowedTokens` / `typeLimits` | 每币一份 | 放开任意代币或放大限额 |
| A9 | 暂停开关 | `Bridge.paused`（pauser = 多签） | 单一布尔 | 停摆或拒绝服务 |

> 注：A1 与 A3 是一对镜像。桥上任何「出金成功但入金未真实发生」的路径都会同时击穿 A1 与 A3。

## 2. 角色定义

| 角色 | 主体 | 权限来源 | 能力 |
| --- | --- | --- | --- |
| R1 普通用户 | 任意 EOA / 合约 | 无许可 | 入金（`receiveTokensTo`/`depositTo`/ERC777 转账）、`claim`、`claimGasless` 的签名方（=收款人） |
| R2 发送方 | 入金发起地址 | 被 `acceptTransfer` 记录为 `senderAddresses[txHash]` | 额外拥有 `claimFallback`：可把已确认的额度领给自己 |
| R3 中继者（relayer） | 任意地址 | 无许可 | 代提交 `claimGasless`，收取收款人签名授权的 `fee` |
| R4 联邦者成员 | `Federation.members[]`（上限 50） | `Federation.isMember` | `voteTransaction`、`emitHeartbeat`；阈值达成即触发 `acceptTransfer` |
| R5 联邦者 owner | 多签 | `UpgradableOwnable.owner()` | 增删成员、改 `required`、改 `bridge` 指向 |
| R6 Bridge owner / pauser | 多签 | `initialize(_manager)` | 改费率/白名单合约/工厂/联邦者/包装币、`setUpgrading`、`pause` |
| R7 AllowTokens owner | 多签 | 初始化 | 代币类型、限额、确认数、`setToken`/`removeAllowedToken` |
| R8 AllowTokens primary | `BridgeProxy` | `__Secondary_init` | 唯一能调 `updateTokenTransfer`、`setToken` 的合约 |
| R9 工厂 primary | `BridgeProxy` | `transferPrimary` | 唯一能委派创建侧链代币 |
| R10 代理管理员 | `ProxyAdmin` | `TransparentUpgradeableProxy` admin 槽 | `upgradeTo` / `upgradeAndCall` —— 可整体替换实现 |
| R11 多签签名人 | 多签 `owners[]` | 构造时设定 | 达到 `required` 即可执行任意 `call`（含升级、改权、转走余额） |
| R12 外部依赖方 | 白名单代币合约、`wrappedCurrency`、ERC1820 注册表 | 被 Bridge 调用 | 其行为直接影响入金/出金正确性（回调、精度、转账语义） |

## 3. 权限矩阵（谁能让什么发生）

| 动作 | 入口 | 允许者 | 影响面 |
| --- | --- | --- | --- |
| 入金 | `receiveTokensTo` / `depositTo` / `tokensReceived` | R1（任意） | 锁定资产、写 `Cross`、扣限额、可能标记 `knownTokenByChain[dest]` |
| 跨链记账 | `acceptTransfer` | 仅 `federation`（R4 集合达成阈值） | 决定谁能领取多少 |
| 领取 | `claim` | R1（任意，需数据匹配） | 出金、写 `claimed` |
| 代领 | `claimFallback` | 仅 `senderAddresses[txHash]` | 收款人身份被替换为发送方 |
| 代付领取 | `claimGasless` | 任意中继者 + 收款人签名 | 出金并按授权扣 `fee` |
| 投票 | `voteTransaction` | R4 成员 | 累计阈值 |
| 增删成员 / 改阈值 | `addMember` / `removeMember` / `changeRequirement` | R5 | 改变信任集合规模与门槛 |
| 改费率 | `setFeePercentage` | R6 | ≤ 10%（`feePercentageDivider/10`），影响每笔入金抽成 |
| 改联邦者 / 白名单 / 工厂 / 包装币 | `change*` | R6 | 可指向恶意实现（治理面） |
| 暂停 | `pause` / `unpause` | R6 | 阻断入金与 `acceptTransfer`；**不阻断 `claim`** |
| 升级窗口 | `setUpgrading` | R6 | 仅阻断入金（`crossTokens`） |
| 创建侧链代币 | `createSideToken` / `createMultipleSideTokens` | R6 | 新币映射 + 白名单登记 |
| 改映射 | `setSideTokenByOriginalAddressByChain` / `setOriginalTokenBySideTokenByChain` | R6 | 决定某代币走「铸造」还是「释放」分支 |
| 改限额 | `setTypeLimits` / `setConfirmations` / `addTokenType` | R7 | 只影响入金侧 |
| 升级实现 | `ProxyAdmin.upgrade*` | R10（其 owner = R11 多签） | 全系统 |

## 4. 信任假设（M2 需逐条证伪）

| 编号 | 假设 | 若不成立 |
| --- | --- | --- |
| T1 | 联邦者集合中至少有 ⌈n/2⌉ 个成员独立诚实（当前部署 5 成员、`required=2` ⇒ 实际门槛 3） | 直接伪造 `acceptTransfer`，凭空造出可领取额度 |
| T2 | 成员私钥不被同时攻破 3 把 | 同上 |
| T3 | 多签签名人不会合谋或被整体攻破 | 通过 `upgradeAndCall` 换成任意实现，桥被清空 |
| T4 | owner 不会误操作（改错映射、放开任意代币、把工厂指到恶意合约） | 分支走错 ⇒ 无抵押铸币 |
| T5 | 白名单代币语义良性：转账不抽税、余额不 rebase、回调不重入作恶 | 记账与实际余额脱钩 ⇒ 桥偿付能力被高估 |
| T6 | `wrappedCurrency` 为标准包装币实现 | 释放路径的 `withdraw` + 原生转账语义被改写 |
| T7 | ERC1820 注册表中 `BridgeProxy` 的 `ERC777TokensRecipient` 实现者指向自身 | 钩子被劫持 ⇒ 入金路径被替换 |
| T8 | 链下联邦者按 `AllowTokens.getConfirmations()` 等待确认深度 | 链上**不校验**该配置（见威胁 S6），reorg 后仍会记账 |
| T9 | 部署时 `ProxyAdmin` 的 owner 已转移给多签 | 单钥即可升级整个桥 |

## 5. 集中度与单点

| 观察 | 依据 |
| --- | --- |
| 升级权与资金权收敛到同一多签，无时间锁、无延迟 | `ProxyAdmin.upgrade*` 仅 `onlyOwner`；`deploy/02` 把 owner 交给多签 |
| 测试网部署脚本使用「1 成员 / required=1」的联邦者配置 | `deploy/07_deploy_federationProxy.js` 的 `getFederationConf`（testnet 分支） |
| 主网用 5 成员 / required=2，但有效门槛 = 3 | `Federation.sol:119` 取 `max(required, n/2+1)` |
| 成员集合可被裁剪到 2 人 | `removeMember` 仅要求 `members.length-1 >= required`，`required` 下限为 2 ⇒ 可退化为 2-of-2 |
| 出金完全不受链上限额约束 | `Bridge.sol` 中 `allowTokens` 仅被调用两次，均在入金侧 |

## 6. 资产—角色映射图

```mermaid
graph TD
    subgraph 治理层
      MS[MultiSigWallet N-of-M]
      PA[ProxyAdmin]
      MS -->|owner| PA
      MS -->|owner| BP
      MS -->|owner| AP
      MS -->|owner| FP
    end
    subgraph 链上合约
      PA -->|upgrade| BP[BridgeProxy]
      PA -->|upgrade| AP[AllowTokensProxy]
      PA -->|upgrade| FP[FederationProxy]
      BP -->|primary| AP
      BP -->|primary| STF[SideTokenFactoryV1]
      STF -->|mint 权| ST[SideToken]
      FP -->|acceptTransfer| BP
    end
    subgraph 参与者
      U[普通用户 R1]
      RX[中继者 R3]
      FD[联邦者成员 R4]
    end
    U -->|入金/claim| BP
    RX -->|claimGasless| BP
    FD -->|vote| FP
    BP -->|锁定资产 A1| BP
    BP -->|铸造 A3| ST
```

---

审计员 · 2026-12-05
