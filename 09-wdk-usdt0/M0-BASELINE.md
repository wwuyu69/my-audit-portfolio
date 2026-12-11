# 项目 9 · M0 基线记录与环境勘察

审计对象：09-wdk-usdt0（@tetherto/wdk-protocol-bridge-usdt0-evm）
阶段：M0 · 基线锚定 / 目录梳理 / 污染源排查 / 隔离与脱敏自检
记录时间：2026-12-12 04:38 (+08:00)
记录人：Little Code Sauce

---

## 1. 基线锚定

字段 | 值
---|---
仓库路径（相对） | <REDACTED_PATH>/09-wdk-usdt0
最新 Commit | 9c2028f1d01c5311e5ee33f9216ea8d7339e4b92
Commit 说明 | Merge pull request #74 from NirmalPatidar/release/v1.0.0-beta.15
Commit 时间 | 2026-12-10 13:00:29 +0100
作者 | Vigan Abdurrahmani
当前分支 | main（跟踪 origin/main，无本地领先/落后标记）
git describe | v1.0.0-beta.15（与 package.json version 1.0.0-beta.15 一致）
远端 | origin → github.com/tetherto/wdk-protocol-bridge-usdt0-evm.git（fetch/push 同源）
提交总数 | 147
受控文件数 | 23
工作区体积（.git） | 0.66 MB

分支清单（本地 + 远端跟踪）：

    * main                                                                     9c2028f [origin/main]
      remotes/origin/HEAD                                                      -> origin/main
      remotes/origin/chore/bump-evm-17                                         ba1e684
      remotes/origin/chore/pr-template-closes-keyword                          a721ac5
      remotes/origin/dependabot/npm_and_yarn/security-major-updates-678b280d76 123d7de
      remotes/origin/develop                                                   e306869
      remotes/origin/main                                                      9c2028f

Tag 序列（近 10）：v1.0.0-beta.15 / .14 / .13 / .12 / .11 / .10 / .9 / .8 / .7 / .6

近 10 次提交（hash|日期|作者|主题）：

    9c2028f1|2026-12-10 13:00:29 +0100|Vigan Abdurrahmani|Merge pull request #74 from NirmalPatidar/release/v1.0.0-beta.15
    f59b8710|2026-12-10 17:08:31 +0530|Nirmal Patidar|chore: release v1.0.0-beta.15
    264b3b5d|2026-12-10 10:28:52 +0530|Nirmal Patidar|Merge pull request #70 from NirmalPatidar/feat/bare-wdk-runtime
    bd205852|2026-12-09 22:17:02 +0530|Nirmal Patidar|Bump @tetherto pins to the bare-wdk-runtime releases
    f25572e3|2026-12-09 22:16:58 +0530|Nirmal Patidar|Swap bare-node-runtime for bare-wdk-runtime
    8b931a6c|2026-12-04 03:42:40 +1100|Jonathan Dunne|Merge pull request #71 from NirmalPatidar/fix/reuse-built-provider
    7f3d16fe|2026-12-03 12:29:37 +0530|Nirmal Patidar|fix: reuse an already-built ethers provider passed by the account
    c3451cfa|2026-11-30 15:30:14 +0100|Vigan Abdurrahmani|Merge pull request #68 from jonathunne/release/v1.0.0-beta.14
    58ea7ee7|2026-11-27 23:15:08 +0700|Jonathan Dunne|chore: release v1.0.0-beta.14
    3a5bbb6e|2026-11-25 17:25:34 +0700|Sunday|feat: add a bridgeMaxTokenFee option for erc-4337 bridges (#67)

结论：基线锁定在 main 的 9c2028f（= tag v1.0.0-beta.15），与 npm 发布版本对齐。后续 M1/M2 所有结论只对应该 hash，不做远端追新。

---

## 2. 目录结构

仓库自身体积小、层次扁平，无构建产物、无 node_modules、无 docs 目录：

    09-wdk-usdt0/
    ├── .github/
    │   ├── ISSUE_TEMPLATE/general.md
    │   ├── PULL_REQUEST_TEMPLATE.md
    │   ├── dependabot.yml
    │   └── workflows/{build.yml, publish.yml}
    ├── src/
    │   ├── abi.js                    (36 行)  ERC20 / OFT / TransactionValueHelper 最小 ABI
    │   ├── config.js                 (248 行) BLOCKCHAINS 25 条链 + TOKENS 2 条 + 两个容差常量
    │   └── usdt0-protocol-evm.js     (554 行) 唯一核心类 Usdt0ProtocolEvm
    ├── tests/
    │   └── usdt0-protocol-evm.test.js (1076 行) 单一测试文件，含 62 个 test 用例
    ├── types/
    │   ├── index.d.ts
    │   └── src/usdt0-protocol-evm.d.ts
    ├── index.js                      (35 行)  ESM 默认导出转发 + JSDoc 类型重导出
    ├── bare.js                       (17 行)  Bare runtime 入口，带 import 属性映射
    ├── package.json / package-lock.json (76 / 10540 行)
    ├── tsconfig.json / .editorconfig / .gitignore / .npmignore / .npmrc
    ├── AGENTS.md                     (41 行)
    └── README.md                     (702 行)

一句话概况：23 个受控文件的纯 JS ESM 库，核心逻辑集中在 src/usdt0-protocol-evm.js 一个类里，配置与 ABI 外置，测试为单文件 Jest 套件，无链上合约源码（本仓库只有调用方 SDK，不含 Solidity）。

实际行数（按读取工具统计，非 wc -l 近似值）：

    文件                                行数
    src/usdt0-protocol-evm.js            554
    tests/usdt0-protocol-evm.test.js    1076
    src/config.js                        248
    README.md                            702
    src/abi.js                            36
    index.js                              35
    bare.js                               17
    types/src/usdt0-protocol-evm.d.ts    224

### 2.1 核心合约（本仓库无 Solidity，等价物为链上调用面）

对外合约交互全部经由 src/abi.js 的三组 ABI，绑定目标来自 src/config.js：

- ERC20_ABI：只有 approve(address,uint256)。用于 4337 路径的授权与撤销。
- OFT_ABI：token() / send(_sendParam,_fee,_refundAddress) / quoteSend(_sendParam,bool) + OFTSent / OFTReceived 事件。LayerZero V2 OFT 标准面。
- TRANSACTION_VALUE_HELPER_ABI：token() / quoteSend(_sendParam,_fee) / send(_oft,_sendParam,_fee)。4337 路径的实际调用目标，代付并转发到 OFT。

链上配置面（config.js，25 条链，均给出 chainId 与 LayerZero eid）：每条链可选持有四个合约键 oftContract / legacyMeshContract / xautOftContract / transactionValueHelper。其中 ethereum、arbitrum、plasma、polygon 四链带 transactionValueHelper（4337 可用）；solana / ton / tron 三条仅作为目标链存在（无 EVM 合约键，chainId 直接取 eid）。代币表两条：USDT0（contractKeys: oftContract + legacyMeshContract，6 位小数）、XAUT0（contractKeys: xautOftContract，6 位小数）。

容差常量：FEE_TOLERANCE = 999n（minAmountLD = amount × 999 / 1000，即固定 0.1% 滑点）；APPROVE_FEE_TOLERANCE = 120n（approveAmount = amount + tokenFee × 120 / 100，即手续费 20% 余量）。

### 2.2 类与调用面（src/usdt0-protocol-evm.js）

Usdt0ProtocolEvm extends BridgeProtocol（来自 @tetherto/wdk-wallet/protocols）

公开方法：

- constructor(account, config)：从 account._config.provider 取 provider。字符串 → JsonRpcProvider；带 getNetwork 函数 → 直接复用；其余 → BrowserProvider。未配置 provider 时 this._provider 保持 undefined。
- bridge(options, config)：普通账户路径 → quoteSendTransaction(oftTx) + 限额校验 + sendTransaction(oftTx)；4337 路径 → 组装 [resetTx?, approveTx, oftTx, revokeTx] 数组整体交给账户打包。
- quoteBridge(options, config)：同一套交易组装，只报价不发送。
- getSupportedChains()：由 BLOCKCHAINS 直出 swidge 形状。
- getSupportedTokens(options)：支持 fromChain / toChain / fromToken 过滤，scope 由 _resolveChainKey 解析（链名、chainId、eid 三者任一命中）。

私有方法：_resolveChainKey / _getChainId（带 this._chainId 缓存）/ _getBridgeTransactions（交易组装主入口）/ _getOftContract（按 targetChain + token 逐个候选合约调 token() 比对）/ _getSourceChainConfiguration（按 chainId 反查源链配置）/ _buildOftSendParam（按目标链分支做收款地址编码与校验）/ _assertValidRecipient / _getTransactionValueHelperContract。

两条执行路径差异（M1 重点）：

- 普通账户：只发 oftTx，value = bridgeFee，直接对 OFT 调 send(sendParam, fee, 账户地址)；token 授权由调用方事先 approve，SDK 不校验也不撤销。
- 4337 账户：走 transactionValueHelper，先 approve 到 helper（amount + tokenFee×1.2），再 helper.send(oft, sendParam, fee)，最后 revoke 到 0；仅当 chainId == 1 且 token 为 USDT 主网地址时，额外读 getAllowance 决定是否插 resetTx（USDT 主网 approve 非零→非零需先归零）。

### 2.3 依赖（package.json，全部精确锁版本）

运行时：
@layerzerolabs/lz-v2-utilities 3.0.114（Options 与 addressToBytes32）
@tetherto/wdk-utils 1.0.0-beta.18（validateEVM/validateSolana/validateTon/validateTron Address）
@tetherto/wdk-wallet 1.0.0-beta.28（BridgeProtocol 基类、协议类型）
@tetherto/wdk-wallet-evm 1.0.0-beta.29
@tetherto/wdk-wallet-evm-erc-4337 1.0.0-beta.29（WalletAccountEvmErc4337 / WalletAccountReadOnlyEvmErc4337，用于 instanceof 分支）
@ton/core 0.61.0（Address.parse，TON workChain 校验）
bare-wdk-runtime ^3.0.2（bare.js 运行时垫片，唯一的 ^ 浮动版本）
ethers 6.17.0（Provider/Contract/编码原语）
tronweb 6.5.2（TronWeb.address.toHex）

开发期：cross-env 10.0.0、jest 30.0.5、standard 17.1.2、typescript 5.8.3（仅 --build:types 出 .d.ts）。

overrides：cookie 1.0.2、tmp 0.2.5（两个已知问题包的钉版）。

值得注意的依赖面事实：tronweb 与 @ton/core 只为「目标链收款地址编码」而引入，却进了运行时主依赖树；bare-wdk-runtime 用了 ^ 浮动而其余全部精确钉版。

### 2.4 测试目录

单文件 tests/usdt0-protocol-evm.test.js，1076 行，62 个 test，全部 provider / 合约替身，无真实 RPC。结构：

- with WalletAccountEvm（普通账户）：bridge 6 例、quoteBridge 3 例、收款地址校验 7 例、getSupportedChains 1 例、getSupportedTokens 11 例
- with WalletAccountEvmErc4337：bridge 14 例、quoteBridge 6 例
- with an ethers provider already built by the wallet manager：1 例（#71 修复的回归）

用例覆盖到 solana / ton / tron 三条非 EVM 目标链的正向路径与拒绝路径（错链地址、TON masterchain workChain -1、TON 校验和被篡改、零地址/销毁地址）。

---

## 3. 污染源排查

排查方式：git ls-files 全量路径正则（patch|fix|doc|audit|report|backup|old|bak|tmp|scratch|hidden|.env|key|secret|mnemonic），另加内容级正则（TODO|FIXME|HACK|XXX|vulnerab|exploit|audit|known issue|workaround），以及 git status --ignored=matching 全量比对。

结论：

1. 无自带 docs/ 目录、无审计报告、无历史修复脚本、无 patch/diff 文件、无备份目录、无 .env、无 node_modules、无 coverage 产物。路径扫描结果为空。
2. 无 TODO/FIXME/HACK/XXX 残留。内容级命中共 4 条，全部落在 package-lock.json 的 glob 包 deprecated 文案（第三方包元数据，与代码无关）。
3. 无未跟踪文件、无被 ignore 的隐藏文件（--ignored=matching 输出为空），工作区与 HEAD 完全一致，无夹带物。
4. 密钥类扫描（0x + 64 hex / PRIVATE KEY / api key / mnemonic / Bearer / URL 内嵌凭据）：命中两条，均为文档示例，不含真实凭据：
   - README.md:98 演示用 seed 短语占位 → <REDACTED>（README 自己写明是示例、不可用于真实场景）
   - README.md:648 仅是「包内部处理私钥」的说明文字
   其余命中全部是测试替身里的 calldata 十六进制字面量（approve / send 的 selector 拼接），属于公开调用数据，无敏感值。

需要 M1 阶段主动隔离的四类「认知污染」，它们会诱导审计走偏：

- README.md 702 行，含完整 API Reference（457-577）、Supported Networks（578-644）与 Security Considerations（645-661）。其安全清单是营销式 checklist（信任 LayerZero、注意 MEV、验证地址），会把注意力引向「用户操作注意事项」而非代码缺陷。审计结论只以代码与链上调用面为准，不引用该清单作为风险依据。
- AGENTS.md 41 行，是给代码代理的写作规范（命名、JSDoc、types/ 不要手改、lint/test 流程）。它是仓库自带的「行为指令」，不构成审计输入，且与本轮纪律无关，直接忽略。
- 提交历史里密集存在历史修复提交，等于提前泄露了已知缺陷面：fix: approve the bridge token that was validated (#66, f6dd17e)、fix: reset USDT allowance before approvals on eth mainnet (#42, 21a2361)、Fix: Validate Addresses (#49, 3125fbb)、fix: pick the erc-4337 value helper by token (4a64110)、fix: report bridge fee in native wei (#50, 026661a)、fix: throw a plain Error when the erc-4337 value helper does not hold the bridged token (1206eec)、fix: reuse an already-built ethers provider (#71, 7f3d16f)。这些提交同时留下了对应的回归测试（test 名称直接说明了修复意图，如 should approve the token it validated, not a later answer from the oft contract）。M1 不得把这些视为「已闭合」，要以当前代码重新验证；也不得因为测试存在就跳过同族路径（普通账户路径没有对偶测试）。
- types/ 是 tsc 产出物、README 与测试命名都是给外部读者的乐观叙述；测试套件 62 例里没有一例覆盖 config 边界、dstEid 覆写、oftContractAddress 覆写的恶意组合。覆盖率不能当作安全性证据。

---

## 4. 隔离与脱敏自检

4.1 Git 状态

    git status --porcelain=v1 -b
    ## main...origin/main

    git diff --stat
    （空）

工作区干净，无修改、无暂存、无未跟踪文件。

4.2 Git 写操作

本轮只执行了以下只读子命令：rev-parse、status、log、branch -a -vv、tag --sort、describe、ls-files、diff --stat、rev-list --count。未执行 commit / push / checkout / switch / reset / stash / fetch / pull / merge / rebase / tag / add / rm / clean 中任何一项。远端配置（git remote -v）仅读取，未改动。

4.3 禁区隔离

- my-audit-portfolio：未进入、未列出、未读取，未出现在任何命令路径中。
- 01-cross-ping 至 07-relay-settlement：未进入、未列出、未读取。
- 08-axelar-amplifier 与 templates、_audit-env、_review：同样未触碰。
- 所有读取操作的路径根均为 <REDACTED_PATH>/09-wdk-usdt0；唯一例外是唯一一次工作区根目录的浅层 Get-ChildItem（用于确认项目 9 存在），该输出未展开任何禁区内容，本轮记录不引用其子项。

4.4 写入范围

本轮新增文件仅一个：publish/M0-BASELINE.md。未在 09-wdk-usdt0 内写入任何文件（包括不新建 audit 目录、不改 .gitignore、不落 node_modules）。未执行 npm install / npm test / npm run build:types，避免产生 node_modules、coverage、types 重写等副作用留痕。

4.5 脱敏

本文件内所有本地绝对路径记为 <REDACTED_PATH>，示例 seed 短语记为 <REDACTED>。无 API Key、无私钥、无真实 RPC/主机地址。链上合约地址属于公开配置，本轮只以「键名 + 所在链」描述，不逐条抄录地址字符串。日志片段只保留字段名与判定结果。

4.6 格式

本文件与今日对话框回复均为明文，未使用折叠语法（无 details/summary），未使用三反引号代码块；所有代码与命令引用以缩进或行内方式呈现。

---

## 5. 观察点清单（M0 只记录，不作结论，交 M1 验证）

1. src/usdt0-protocol-evm.js:436-440 —— _getOftContract 中 configuration 为 null 时，错误消息模板仍解引用 configuration.chainId，实际会抛 TypeError 而非预期的业务错误。与 4.3 节同族：_getTransactionValueHelperContract 的 540-541 行也用了 configuration?.transactionValueHelper 判定后立即解引用 configuration.chainId。
2. 限额比较边界不一致：bridge() 中 4337 路径 183 行 tokenFee > bridgeMaxTokenFee 抛错（相等放行，且有专用测试锁定该行为），而 191 行 与 202 行的 fee + bridgeFee >= bridgeMaxFee 用 >=（相等即拒）。同一函数内两种边界语义并存。
3. minAmountLD 由 FEE_TOLERANCE = 999n 硬编码为 0.1% 滑点，bridge() 与 quoteBridge() 均无参数暴露；调用方无法按代币波动收紧，也无法在 OFT 侧动态费率变化时避免 revert。
4. 4337 路径 approveAmount = amount + tokenFee × 1.2，超出实际需要；撤销依赖 bundle 内 revokeTx 顺序与原子性。若账户实现或 bundler 对 userOperation 内多笔 call 的失败语义不是整体回滚，残余授权面需要单独评估。
5. resetTx 只在 chainId == 1 且 token 为 USDT 主网地址时插入；其他链上的非标准 ERC20（如要求先归零的旧实现）走同一 approve 流程，仅有 tokenFee 20% 余量兜底。
6. oftContractAddress 与 dstEid 均可由调用方覆写。4337 路径对 oftContractAddress 做了 token() 一致性校验（361-367），普通账户路径完全没有该校验（347-352 直接 new Contract(...) 并使用），approve 目标由调用方自选账户 approve 决定。dstEid 覆写在两路径均无与 targetChain 的交叉校验，可构造 targetChain=A、dstEid=B 的组合；sendParam.to 的编码分支跟着 targetChain 走。此为 M1 首要验证项。
7. tokenFee 取自 helper 的 quoteSend 报价，与实际执行时的链上状态可能漂移；代码中没有对实际扣费的二次校验，漂移只会表现为 revert 或用户多付，不会显式告警。
8. getSupportedTokens 的 fromToken 过滤只比对 symbol（280、297 行），与 TOKENS 的 contractKeys 支持性判定是两套逻辑；过滤走的是 symbol 而非 token 地址，语义与 swidge 规范的 token 标识存在偏差。
9. _chainId 缓存（332-340）无失效机制；provider 若被上层热切换（#71 引入的复用路径让外部 provider 直接进对象），缓存会与真实网络脱节。M1 需确认是否可触发。
10. 25 条链的合约地址全部硬编码在 config.js，无校验和验证、无多签或治理锚点说明；地址一旦拼错或指向旧部署，SDK 层面不可发现（尤其 legacyMeshContract 这类历史合约键）。

---

## 6. M0 交付判定

- 基线锚定：完成，hash 9c2028f1d01c5311e5ee33f9216ea8d7339e4b92 / main / v1.0.0-beta.15。
- 目录梳理：完成，23 文件全量清单已核，核心逻辑集中于单一类文件。
- 污染源排查：完成，无 docs、无修复脚本、无未跟踪物；已登记 4 类认知污染（README 安全清单、AGENTS.md、历史修复提交与对应回归测试、types 产出物）。
- 隔离脱敏：完成，工作区 clean，未触禁区，仅写入 publish/，无 Git 写操作。
- 遗留：node_modules 未安装，未跑 lint / test / build:types，本轮不产出可执行证据；M1 是否建独立工作副本（避免在 09 目录内落依赖）待确认。
