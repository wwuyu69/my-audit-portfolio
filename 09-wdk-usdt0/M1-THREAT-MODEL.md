# 项目 9 · M1 跨链信任边界与威胁建模

审计对象：09-wdk-usdt0（@tetherto/wdk-protocol-bridge-usdt0-evm）
基线：commit 9c2028f1d01c5311e5ee33f9216ea8d7339e4b92 / main / v1.0.0-beta.15
阶段：M1 · 双覆写穿透 / 历史修复穿透 / M2 检查清单
记录时间：2026-12-12
记录人：Little Code Sauce

---

## 0. 本轮工作环境（隔离副本）

工作副本：<REDACTED_PATH>/publish/m1-workcopy
- 由 09-wdk-usdt0 复制（排除 .git / node_modules / coverage），原仓库全程只读，git status 仍为 ## main...origin/main，git diff 为空。
- npm ci 装入 719 个包，产物全部落在副本内。tronweb 6.5.2 声明 engines 要求 node ^22.23.4，本机 v22.22.3，仅告警，不影响本轮结论。
- 基线测试：jest 单套件 54 个 test 全绿，6.2 s。
  （M0 记录里写的「62 例」是把 8 个 describe 与 54 个 test 一起数了，实际断言用例 54 个，此处更正。）
- PoC 脚本：<REDACTED_PATH>/publish/m1-workcopy/poc/m1-poc.mjs，纯本地桩，无网络、无真实私钥、无真实资产。下文 S1 至 S8 即该脚本的输出编号。

---

## 1. 信任边界模型

### 1.1 资产

- 用户 ERC20 余额（USDT0 / XAUT0 / 主网 USDT）
- 用户原生币余额（作为 LayerZero 跨链费）
- 用户对 OFT 或 transactionValueHelper 的 allowance
- 跨链消息的目的地完整性（钱最终落在哪条链、哪个地址）

### 1.2 参与方与不可信输入

输入项 | 由谁给 | SDK 是否校验 | 实际信任假设
---|---|---|---
targetChain | 调用方 | 只校验是否在 BLOCKCHAINS 内（且仅自动解析路径） | 调用方按用户真实意图传入
dstEid | 调用方，可选 | 完全不校验，直接覆盖目标链 eid | 调用方不会与 targetChain 冲突
oftContractAddress | 调用方，可选 | 仅 4337 路径校验 token()，标准路径零校验 | 该地址指向诚实 OFT 实现
token | 调用方 | 间接：4337 路径要求 helper.token() 与 oft.token() 都等于它 | 传入的是真实被桥代币
recipient | 调用方 | 按 targetChain 的 VM 类型做格式校验 | 收款地址与真实目的地一致
amount | 调用方 | BigInt 化，无上下界、无最小额 | 用户确认过的数量
provider（RPC） | 调用方注入的账户配置 | 无 | RPC 诚实，返回真实 chainId 与真实 eth_call 结果
transactionValueHelper | 仓库配置 | 无（来自 config.js） | 链上部署与配置一致
helper 与 OFT 的链上行为 | 不在本仓库 | 无 | 合约实现符合 OFT 语义

一句话的核心信任假设：SDK 把「目的地」与「合约地址」两组参数视为彼此独立且各自可信，并用不可信合约的自述返回（token() / quoteSend()）作为唯一交叉校验依据；RPC 与 helper 的链上实现被视为信任根。

### 1.3 消息构造数据流（标准账户路径）

步骤 | 位置 | 产物 | 可控源
---|---|---|---
1 | _getBridgeTransactions 入参解构 | targetChain / recipient / token / amount / oftContractAddress / dstEid | 全部调用方
2 | new Contract(oftContractAddress, OFT_ABI) | oftContract | oftContractAddress，无校验
3 | _buildOftSendParam(targetChain, recipient, amount, dstEid) | sendParam = { dstEid, to, amountLD, minAmountLD, extraOptions, composeMsg, oftCmd } | dstEid 覆写、to 由 targetChain 分支决定
4 | oftContract.quoteSend(sendParam, false) | bridgeFee | 不可信合约返回值
5 | 组装 oftTx = { to: oftContract.target, value: bridgeFee, data: send(sendParam, fee, 账户地址) } | 待签名交易 | value 直接取自第 4 步
6 | account.quoteSendTransaction(oftTx) → 若 bridgeMaxFee 已配置则比较 → account.sendTransaction(oftTx) | 广播 | —

第 3 步与第 5 步之间没有任何一致性检查：dstEid 决定消息去哪条链，to 却由 targetChain 决定编码方式；value 由被调用合约自行报价。

---

## 2. 攻击面 A：dstEid 与 targetChain 解耦

### 2.1 事实

- src/usdt0-protocol-evm.js:519  dstEid: dstEidOverride ?? BLOCKCHAINS[targetChain].eid。
- 519 行之后到 552 行结束，没有任何一处把 dstEid 与 targetChain、BLOCKCHAINS[targetChain].type 或 eid 白名单做交叉校验。
- 收款地址编码分支（484 至 512 行）只看 targetChain：ton 走 workChain 校验加 raw hash、tron 走 toHex 加零地址判定、solana 走 base58 解码后左侧补零到 32 字节、其余按 EVM 走 addressToBytes32（左侧补 12 个零字节）。
- README 368 至 414 行把 dstEid 作为官方示例特性提供（Custom Contract Address and Destination EID Overrides），并同时演示 oftContractAddress 与 dstEid 一起传。

结论：recipient 的「按目标链校验」这一安全属性，只对 targetChain 成立，对真实目的地 dstEid 不成立。攻击者只要控制 dstEid，就能让一个格式完全合法的收款地址被投递到另一条链。

### 2.2 证据 S1：solana 收款地址加 EVM 目的 eid

输入 targetChain=solana、recipient=9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM（合法 base58 公钥）、dstEid=30101（Ethereum）。

    实际 sendParam.dstEid = 30101
    实际 sendParam.to     = 0x7e8c088760bfde1dddcf32c17f209b8242ee52aaf131facd88d0ea2c6d0b06f2
    EVM 端点会取的低 20 字节 = 0x7f209b8242ee52aaf131facd88d0ea2c6d0b06f2

EVM 侧 OFT 对 bytes32 收款地址的取法是截取低 20 字节，于是这条消息会把资金记到一个由 solana 公钥后 20 字节派生的 EVM 地址上，没有任何人持有该地址的私钥。这是不可逆的销毁路径，不是「误链」。

### 2.3 证据 S6：正牌 OFT 加 dstEid 覆写（不需要自定义合约）

输入 targetChain=arbitrum（eid 应为 30110）、dstEid=30101，不传 oftContractAddress，于是走 _getOftContract 自动解析出 ethereum 的 oftContract（0x6C96...1dee）。

    targetChain = arbitrum（eid 应为 30110）
    实际 sendParam.dstEid = 30101
    sendParam.to = 0x0000...000012345678（EVM 地址左侧补零）
    tx.to = 0x6C96dE32CEa08842dcc4058c14d3aaAD7Fa41dee（正牌 OFT）

此时 approve 目标是正牌合约、报价真实、无任何异常可观察，用户以为桥到 Arbitrum，资金实际发往 Ethereum 上的同一地址。若目标地址是合约或交易所充值地址，等同丢失。

### 2.4 组合矩阵

targetChain | dstEid 指向 | to 的编码 | 结果
---|---|---|---
EVM 链 | 另一条 EVM 链 | 左补零 20 字节地址 | 误链投递（同私钥下可找回，CEX 或合约地址则丢失）
EVM 链 | solana / ton | 左补零 20 字节 | solana 侧得到 12 个零字节开头的非法公钥，消息 stuck 或丢失
solana | EVM 链 | 32 字节公钥 | EVM 侧取低 20 字节，永久销毁
ton | EVM 链 | 32 字节 raw hash | 同上，永久销毁
tron | EVM 链 | 0x41 前缀 21 字节转 bytes32 | EVM 侧取低 20 字节，永久销毁

### 2.5 判定

- 资金丢失：成立（2.2 与 2.4 的后三行是不可恢复的销毁）。
- 非法跨链（不经用户意图的目的地）：成立，且使用正牌 OFT 时链上无任何异常信号。
- 前提：调用方把 dstEid 暴露给不可信输入或未做映射校验。SDK 侧本可以零成本拦住（校验 dstEid 属于已知 eid 集合，且其对应链的 VM 类型必须与 targetChain 一致），当前一行都没有。
- 严重度：高。可利用性取决于集成方式，但 README 把它作为示例特性，集成方照抄即中。

---

## 3. 攻击面 B：oftContractAddress 的自证陷阱

### 3.1 标准账户路径：零校验加 value 直取

代码事实（347 至 352、417 至 425 行）：

- 传了 oftContractAddress 就直接 new Contract(oftContractAddress, OFT_ABI, provider)，既不校验 token()，也不校验该地址是否在白名单内。
- bridgeFee 直接取自该合约的 quoteSend 返回值，随后原样写进 oftTx.value。
- 唯一的金额闸门是 202 行：仅当 this._config.bridgeMaxFee !== undefined 时才比较。构造函数的 config 默认是 {}，README 的 Quick Start 也没有强制配置 bridgeMaxFee。

证据 S2（未配置 bridgeMaxFee，桥接 1 USDT）：

    tx.to    = 0x00000000000000000000000000000000deadbeef
    tx.value = 5000000000000000000 wei
    返回 bridgeFee = 5000000000000000000  fee = 21000000000000
    bridge() 未抛出，交易已交给账户签名

即：一个由调用方传入的合约地址，可以让 SDK 构造一笔把 5 个原生币打给它的交易，唯一约束是用户余额。SDK 返回对象的 bridgeFee 字段还会如实汇报这个数字，调用方若只展示 fee 而不看 bridgeFee，用户界面可能只显示 gas。

证据 S3（配置 bridgeMaxFee = 1e18 后同一路径）：

    Exceeded maximum fee cost for bridge operation.

闸门有效，但它是可选的，默认不启用。

证据 S4（标准路径不校验 token 一致性）：

    合约自述 token 为 0x...0001（与传入 USDT 不符），bridge() 仍然成功: 0xfeedface
    tx.to = 0x00000000000000000000000000000000deadbeef

结论：#66 引入的 token 一致性校验完全没覆盖标准账户路径。

### 3.2 4337 路径：#66 的校验可被伪造 token() 满足

4337 路径的校验链只有两条，且都以不可信合约为权威：

1. 361 至 367 行：oftToken = await oftContract.token()，与入参 token 比较。
2. 546 至 550 行：helperToken = await contract.token()，与入参 token 比较。

第 1 条读的是攻击者合约自己的答案。攻击者让 token() 返回主网 USDT 地址即通过。第 2 条读的是 config 里的真 helper，无法伪造，但它的作用只是确认 helper 托管的是 USDT，不确认 oftContract 是不是真 OFT。

证据 S5（4337 账户，oftContractAddress 为攻击者合约，其余参数全部合法）：

    打包的交易序列长度 = 3
    approveTx.to = 0xdAC17F958D2ee523a2206206994597C13D831ec7（真实 USDT）
    approve 的 spender = 0xbCc12949743a4FC86700Eb58c241FbaF722e2d73（配置里的真实 helper）
    approve 的 amount  = 1000012（等于 1,000,000 加 tokenFee 乘 1.2）
    oftTx.to = 0xbCc12949743a4FC86700Eb58c241FbaF722e2d73（真实 helper）
    helper.send 第一个参数 _oft = 0x00000000000000000000000000000000DeaDBeef（攻击者合约）
    revokeTx 的 spender = helper，amount = 0
    tokenFee = 10  bridgeFee = 1000000000000000

即：SDK 如实向真实 helper 授权了 1,000,012 个基础单位的 USDT，然后让 helper 把这次跨链转发给一个攻击者合约。helper 会按自己的实现把用户额度划走并交给 _oft 参数指向的合约。资金离开用户钱包这一步在 SDK 侧完全「合规」：token 校验通过、helper 校验通过、金额上限校验通过、撤销动作也在。

### 3.3 判定

- 标准路径：任意合约可索取任意原生币（上限等于余额），并作为 send 调用目标执行。资金丢失成立，且不需要用户做过任何 approve。
- 4337 路径：任意合约可成为被桥目标，用户的 ERC20 授权会被真实 helper 消费掉。资金丢失成立，且通过了全部既有校验。
- 前提：调用方把 oftContractAddress 暴露给不可信输入（README 官方示例即如此），以及 helper 的实现确实以 _oft 入参为准（helper 源码不在本仓库，需 M2 按链上字节码核实；若 helper 有白名单则此路径降级）。
- 严重度：高（标准路径的原生币清空是直接的余额损失，且默认无上限）。

---

## 4. 攻击面 C：历史修复穿透

### 4.1 #66（f6dd17e）approve the bridge token that was validated

修复内容：把 approve 目标从 oftContract.token() 的二次读取改为入参 token，并在 oftContractAddress 存在时校验 oft.token() 等于 token。

穿透结论：修复不彻底，三处残留。

1. 校验的权威是被校验对象自己。token() 是攻击者合约的返回值，S5 已证伪。
2. 只覆盖 4337 路径。标准路径（347 至 352 行）连 token() 都不读，S4 已证。
3. 没有地址白名单。合法的 oftContractAddress 集合本可以来自 config.js（25 条链的 oftContract / legacyMeshContract / xautOftContract），SDK 完全有能力做集合成员判定，却没有做。这是本次最省力的修复点。

### 4.2 #42（21a2361）reset USDT allowance before approvals on eth mainnet

修复内容：当 chainId 为 1 且 token 为主网 USDT 时，先读 getAllowance，非零则插入一笔 approve(helper, 0)。

穿透结论：功能可用，边界与依据都有残留。

1. 判定依据在 #66 之后从 oftContract.token() 换成了入参 token，这反而使该判定重新变成调用方可控值；目前靠 helper.token() 等于 token 这一条兜住，属于间接依赖。
2. chainId 取自 provider.getNetwork()，而 provider 由调用方注入，#71 之后甚至允许把外部已构建的 provider 对象原样复用。谎报 chainId 的 RPC 会让重置逻辑静默失效（结果是 revert，不是盗币）。
3. 只在主网触发。其它链上同样要求先归零的 USDT 变体不会被处理，表现为 approve revert（可用性问题）。
4. 读 allowance 与打包执行之间存在时间窗，窗口内 allowance 变化会导致整笔 userOp revert（可用性，非安全）。
5. revokeTx 在 #67 之后无条件把 helper 的授权归零，会连带清掉用户此前对 helper 的既有授权。这不是漏洞，但属于行为变化，M2 需确认是否与「预授权」用法冲突。

### 4.3 其它历史修复的验证结论

提交 | 结论
---|---
#49 3125fbb 地址校验 | 四种 VM 的格式校验与零地址判定都到位，TON workChain 与 Tron 0x41 前缀零地址都有专测。残留正是本报告核心：校验锚在 targetChain，而真实目的地是 dstEid。
#50 026661a bridgeFee 用原生 wei | 当前代码一致（标准路径的 bridgeFee 直接来自 quoteSend，4337 路径等于 helper 报价的 nativeFee）。但标准路径的这个值仍来自不可信合约。
#33 87f4082 erc4337 捆绑 approve | 已演进为 resetTx? 加 approveTx 加 oftTx 加 revokeTx 的原子批次，撤销动作齐全。
#65 #67 tokenFee 与 bridgeMaxTokenFee | tokenFee 用 helper.quoteSend 与 amount 的差值，校验为 tokenFee 大于 bridgeMaxTokenFee 才拒（相等放行，有专测锁定）。与 bridgeMaxFee 的 >= 语义不一致，属规格不统一，非漏洞。
#71 7f3d16f provider 复用 | 只影响构造，不影响参数校验面。副作用是外部 provider 直接成为信任根（见 5.1）。

### 4.4 批次原子性核实（影响 #67 撤销是否可靠）

wdk-wallet-evm-erc-4337 中 WalletAccountEvmErc4337 extends WalletAccountReadOnlyEvmErc4337（已核实类层级），sendTransaction 接收数组后经 _sendUserOperation 到 _buildUserOperation 打成单个 UserOperation。单 userOp 内多 call 走 executeBatch，任一 call revert 则整笔回滚。因此「approve 成功但 revoke 未执行」的残留授权在 4337 路径下不成立。这是本次穿透里少数确认闭合的点。

---

## 5. 其它信任边界与次要缺陷

### 5.1 RPC 即信任根

- 源链配置由 _getSourceChainConfiguration 用 provider.getNetwork().chainId 反查。
- token() 与 quoteSend() 的返回值全部来自 provider.call。
- _chainId 有一次缓存（332 至 340 行），无失效机制；#71 之后外部 provider 对象可直接进入协议实例，缓存可能与真实网络脱节，导致选错源链配置、用错 OFT 与 helper。
- 恶意或被劫持的 RPC 可以同时伪造 chainId、token() 返回值与报价，等价于绕过 #66 与 #42 的全部判断。SDK 没有任何多源交叉验证。

### 5.2 extraOptions 为空

_buildOftSendParam 用 Options.newOptions().toBytes()，实测输出 Uint8Array [0, 3]，即空 options 数组，没有为目标链 lzReceive 指定 gas。目标链执行 gas 不足时消息会停在 endpoint 等待重试，SDK 侧无提示、无重试接口。

### 5.3 lzTokenFee 被强制归零

4337 路径 381 行与标准路径 419 行都把 fee.lzTokenFee 写死为 0，丢弃了 quoteSend 返回的 lzTokenFee，同时 quoteSend 的第二个参数固定传 false。若某条链的 OFT 配置为以 LZ 代币支付，会直接 revert。

### 5.4 错误语义

- _getOftContract 在 configuration 为 null 时，439 行的模板仍解引用 configuration.chainId，抛 TypeError（S8 实测：Cannot read properties of undefined (reading eid)，来自 519 行的 BLOCKCHAINS[targetChain].eid，未知 targetChain 加自定义 oft 会先撞这一条）。
- _getTransactionValueHelperContract 540 至 541 行同一模式：判空后仍解引用。
- 影响是鲁棒性与可观测性（集成方拿到 TypeError 而非业务错误），不构成资金风险。

### 5.5 getSupportedTokens 与 bridge 的标识不一致

getSupportedTokens 返回的 token 字段是符号（USDT0 / XAUT0，302 行），而 bridge 的 token 入参注释与全部示例都要求是 ERC20 地址。集成方若把发现接口的返回值直接喂给 bridge，会得到「Token 不支持」类错误。属接口一致性缺陷。

### 5.6 金额边界

- amount 无最小额校验；amount=1 时 minAmountLD=0（S7 实测 999 得 998、1000 得 999、1000000 得 999000），滑点固定 0.1% 且不可由调用方收紧。对 6 位小数代币，0.1% 相当于最多 1000 个基础单位，正牌 OFT 的正常扣费远小于此，因此这条不是主要风险，但「不可收紧」意味着费率异常时无法自保。
- amount 传负值会被 ethers 的 uint256 编码拒绝，无绕过。

---

## 6. 威胁建模表

编号 | 威胁 | 前提 | 影响 | 现有缓解 | 残余
---|---|---|---|---|---
T1 | dstEid 覆写导致跨 VM 编码错配 | 调用方透传 dstEid | 资金永久销毁 | 无 | 100%
T2 | dstEid 覆写导致误链投递 | 调用方透传 dstEid | 资金误链，CEX 地址等同丢失 | 无 | 100%
T3 | oftContractAddress 指向恶意合约，标准路径 | 透传该参数且未配 bridgeMaxFee | 原生币余额被清空 | 可选 bridgeMaxFee | 默认无上限
T4 | oftContractAddress 加伪造 token()，4337 路径 | 透传该参数 | ERC20 授权被真实 helper 消费至恶意合约 | #66 的 token 相等校验 | 校验可被骗
T5 | 恶意 RPC 伪造 chainId、token()、报价 | 账户使用不可信 RPC | 绕过 #42 与 #66，报价失真 | 无 | 完全依赖 RPC
T6 | 残留授权 | 4337 路径 revoke 未执行 | 额度被后利用 | 单 userOp 原子批次 | 已闭合
T7 | 目的链 gas 不足导致消息挂起 | extraOptions 为空 | 资金卡在 endpoint | 无 | 需人工 retry
T8 | 误用发现接口返回值 | token 符号与地址混用 | 功能失败 | 无 | 无资金风险

---

## 7. M2 验证清单（CheckList）

### 7.1 环境搭建（每轮复现前执行）

步骤 | 命令/动作 | 期望
---|---|---
E1 | 在 publish/ 下复制 09-wdk-usdt0 为新副本（排除 .git） | 原仓库 git status 保持干净
E2 | 副本内 npm ci | 719 个包，仅 EBADENGINE 告警
E3 | 副本内 npx jest --silent | 54 passed，作为回归基线
E4 | 副本内 node poc/m1-poc.mjs | S1 至 S8 输出与本报告一致
E5 | 每轮结束后删除副本内的 node_modules 与 coverage，不写回 09 目录 | 09 目录零新增文件

### 7.2 用例（触发条件、预期异常、判定）

C1 dstEid 跨 VM 销毁
- 触发：targetChain=solana，recipient 为合法 base58 公钥，dstEid=30101，amount=1000000。
- 预期：SDK 不抛错，sendParam.dstEid=30101，sendParam.to 为 32 字节且前 12 字节非零。
- 判定：修复前必现；修复后应抛「dstEid 与 targetChain 不一致」类错误。
- 采集：解码后的 sendParam 全字段。

C2 dstEid 误链（正牌 OFT）
- 触发：targetChain=arbitrum，dstEid=30101，不传 oftContractAddress。
- 预期：tx.to 为 ethereum 的正牌 OFT，sendParam.dstEid=30101。
- 判定：无任何校验即为缺陷成立。
- 采集：tx.to、sendParam.dstEid、bridgeFee。

C3 标准路径原生币索取
- 触发：oftContractAddress 为桩合约，其 quoteSend 返回 5e18，未配置 bridgeMaxFee。
- 预期：bridge() 成功，tx.value=5e18，tx.to 为桩地址。
- 判定：必现；修复后应在无上限时拒发或强制要求上限。
- 采集：tx 全文、返回的 bridgeFee。

C4 bridgeMaxFee 闸门有效性
- 触发：同 C3，额外配置 bridgeMaxFee=1e18。
- 预期：抛 Exceeded maximum fee cost for bridge operation。
- 判定：闸门有效但可选，记录为「默认不安全」。

C5 标准路径 token 一致性缺失
- 触发：桩合约 token() 返回与入参不同的地址。
- 预期：bridge() 仍成功。
- 判定：与 4337 路径行为不一致，属缺陷。

C6 4337 伪造 token() 穿透 #66
- 触发：4337 账户加 oftContractAddress 为桩（token() 返回真 USDT）加真 helper 地址。
- 预期：approve 到真 USDT、spender 为真 helper、额度为 amount 加 tokenFee 乘 1.2；helper.send 的 _oft 为桩地址。
- 判定：必须解码 calldata 逐字段核对，不能只看是否抛错。
- 采集：三段 calldata 的 selector 与全部参数、tokenFee、bridgeFee。

C7 #42 重置触发条件
- 触发：chainId 桩为 1 且 token 为主网 USDT，getAllowance 分别返回 0 与 5。
- 预期：返回 0 时批次长度为 3（approve、oft、revoke）；返回 5 时为 4（reset、approve、oft、revoke）。
- 判定：与 187 行三元表达式一致即合规；再把 chainId 桩改为 42161，确认重置消失。

C8 原子性
- 触发：4337 批次中让 oftTx 桩抛错。
- 预期：整笔 userOp 回滚，不留残留授权。
- 判定：需在真实账户实现上验证（abstractionkit executeBatch），本轮仅从源码推断。

C9 未知 targetChain
- 触发：targetChain 为未配置的链名加自定义 oft。
- 预期：TypeError（Cannot read properties of undefined）。
- 判定：鲁棒性缺陷，记录不升级。

C10 零值与边界金额
- 触发：amount=0 与 amount=1。
- 预期：amount=1 时 minAmountLD=0；amount=0 时 approveAmount=0，交易仍会发出。
- 判定：低危，确认是否应拒绝零额桥接。

C11 helper 真实行为
- 触发：取四条链（ethereum / arbitrum / plasma / polygon）的 helper 地址，读链上字节码，确认 send 是否以 _oft 入参为准、是否有白名单。
- 预期：若无白名单，T4 由「推断」升级为「确认可利用」。
- 判定：这是 M2 唯一需要链上数据的一步，其余全部可离线完成。

### 7.3 通过判据（回归用）

- 修复后 C1、C2、C3、C5、C6 必须全部抛错。
- C4 的闸门语义统一为 >= 或 >（当前 bridgeMaxFee 用 >=、bridgeMaxTokenFee 用 >）。
- C9 至少抛业务错误而非 TypeError。
- 54 个既有 test 不得回归。

---

## 8. 本轮自我更正与保留

1. M0 写的「62 个 test」实为 8 个 describe 加 54 个 test，此处更正。
2. M0 观察点 3 推测「小额桥接 minAmountLD=0」，实测 amount=999 时仍为 998，只有 amount=1 才为 0，风险等级下调为低。
3. T4（4337 伪造 token()）的最终影响取决于 helper 的链上实现，helper 源码不在本仓库，只能按 _oft 入参传递推断，M2 的 C11 负责定案。在此之前按「高」记录，不按「已确认可利用」定性。
4. 本轮未做任何链上调用、未接触真实资产或凭据；全部结论来自源码阅读与本地桩。

---

## 9. 隔离与脱敏自证

- 全部操作限于 <REDACTED_PATH>/publish/m1-workcopy 与 <REDACTED_PATH>/publish/M1-THREAT-MODEL.md。
- 09-wdk-usdt0 全程只读：git status 输出 ## main...origin/main，git diff 为空，目录内无新增文件（node_modules、coverage、poc 全部在副本内）。
- my-audit-portfolio 与 01 至 07 目录未进入、未列出、未读取。
- 未执行任何 Git 写操作，仅 rev-parse、status、log、show、ls-files、diff。
- 本文件内绝对路径记为 <REDACTED_PATH>；桩地址一律用 0x000...deadbeef 这类明显占位值；不含 API Key、私钥、助记词、真实 RPC 地址；真实链上合约地址只保留公开正牌 OFT 与 helper 各一处用于说明，未批量抄录 25 条链的地址表。
- 格式：明文，无折叠标签，未使用三反引号代码块，代码与输出以缩进呈现。
