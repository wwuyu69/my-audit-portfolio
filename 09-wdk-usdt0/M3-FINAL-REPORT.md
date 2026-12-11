# 项目 9 · 最终安全审计报告

文档编号：AUDIT-09-USDT0-EVM-2026-12
审计对象：09-wdk-usdt0，包名 @tetherto/wdk-protocol-bridge-usdt0-evm
审计基线：commit 9c2028f1d01c5311e5ee33f9216ea8d7339e4b92，分支 main，tag v1.0.0-beta.15
审计阶段：M0 基线记录 / M1 威胁建模 / M2 漏洞验证 / M3 终稿
报告日期：2026-12-12
审计执行：Little Code Sauce

---

## 1. 文档信息与审计基线

### 1.1 审计对象

项 | 内容
---|---
仓库 | tetherto/wdk-protocol-bridge-usdt0-evm
语言与模块制式 | JavaScript（ES2015+），纯 ESM
代码规模 | 23 个受控文件；核心逻辑集中在 src/usdt0-protocol-evm.js（554 行）
依赖面 | 8 个运行时依赖（含 ethers 6.17.0、tronweb 6.5.2、@ton/core 0.61.0、@layerzerolabs/lz-v2-utilities 3.0.114），4 个开发期依赖
测试面 | 单文件 Jest 套件，54 个用例，全部使用替身，无真实 RPC
是否含链上合约源码 | 否。本仓库是调用方 SDK，链上合约（OFT、transactionValueHelper）不在范围内，仅通过 ABI 调用

### 1.2 范围与方法

覆盖：src/ 全部三个文件、index.js、bare.js、types/ 声明、config.js 的 25 条链与 2 个代币配置、README 中作为官方用法承诺的接口语义、package.json 的依赖与导出面。

方法：源码逐行审读；以本地桩替换 provider 与账户，对 SDK 构造出的待签名交易做 calldata 级解码核对；对历史修复提交做 diff 穿透并构造反例；对链上侧行为采用公开审计报告作为外部事实来源。

不在范围：OFT 合约与 LayerZero 端点实现、transactionValueHelper 源码（仅按公开审计与 ABI 推演，见 4.3 与第 8 节）、wallet 层账户实现的密码学正确性、打包与发布流水线。

### 1.3 结论可信度与限制

- F1、F2、F4 为纯 SDK 侧逻辑缺陷，结论完全由本仓库代码与可执行 PoC 决定，可信度高。
- F3 的 SDK 侧缺陷同样可执行复现；其「资金最终落入攻击者」的最后一环依赖 helper 的链上实现，本轮以 OpenZeppelin 2025-11-03 的公开审计为旁证确认，不再追加字节码核对，按第 8 节记为已知限制。
- 本轮未做任何链上调用、未使用真实私钥与资产；所有交易均由桩记录而不广播。

---

## 2. 执行摘要

### 2.1 整体安全评估

该 SDK 的工程质量较高：目录扁平、依赖精确钉版、ABI 最小化、地址校验覆盖四种虚拟机的格式与零地址、批次原子性与授权撤销均已实现、54 个回归用例中相当一部分是为历史缺陷补的。单看每个函数都没有明显的内存安全或算术问题。

问题集中在参数之间的语义绑定缺失。SDK 把「目的地」「合约地址」「代币地址」三组参数视为彼此独立且各自可信：目的地由 dstEid 决定，收款地址的编码与校验却只按 targetChain 进行；合约地址由调用方给定，其是否诚实却只由该合约自己返回的 token() 来证明；代币地址由调用方给定，其与合约的对应关系在标准账户路径上完全不被检查。三个缺失叠加，使一份「参数全部合法、校验全部通过」的调用可以把资金送到任意链、任意合约。

从攻击者视角，这意味着 SDK 在默认配置下不能保证「用户签名的那笔交易，执行的是用户想做的事」。这类缺陷不会在单元测试里暴露，因为测试只验证「给定参数时构造出什么交易」，而不验证「参数之间是否自洽」。

### 2.2 漏洞统计

编号 | 名称 | 严重度 | CVSS 3.1 | 状态
---|---|---|---|---
F1 | 跨链目的地错配（dstEid 覆写绕过收款地址校验） | 高危 | 8.1 | 已复现并定案
F2 | 标准账户路径 OFT 自证缺失导致原生币被任意索取 | 高危 | 8.1 | 已复现并定案
F3 | 4337 路径 helper 授权被劫持（历史修复 #66 可绕过） | 高危 | 8.1 | 已复现，链上环节有审计旁证
F4 | #42 的 allowance 重置保护可被 RPC 自报 chainId 绕过 | 低危 | 3.1 | 已复现并定案

统计：高危 3，中危 0，低危 1，信息级若干（见 6.6）。可执行 PoC 7 条，7 条全部复现，退出码 0；同副本内 54 个既有用例无回归。

### 2.3 核心结论

1. 三个高危共享同一根因家族：参数之间缺少交叉校验，且把不可信对象的自述值当作校验依据。修复必须从「补校验」升级为「白名单 + 一致性绑定」，否则补一处会被另一条路径绕过（#66 的现状即是例证）。
2. 三处高危在默认配置下均可触发：dstEid 与 oftContractAddress 是 README 明文示例的可选参数，bridgeMaxFee 默认为 undefined，4337 路径的 token() 校验在默认配置下即为唯一防线。
3. 现有测试套件无法拦下这三类问题，因为它不构造「参数互相矛盾」的输入。修复必须同时补对抗性用例，否则回归无意义。

---

## 3. 审计范围与方法

### 3.1 代码面

文件 | 行数 | 角色 | 本轮关注点
---|---|---|---
src/usdt0-protocol-evm.js | 554 | 唯一核心类 Usdt0ProtocolEvm，继承 BridgeProtocol | 交易组装、收款地址编码、OFT 解析、费用校验、两条账户路径分支
src/config.js | 248 | 25 条链（chainId 与 LayerZero eid）与 2 个代币 | 作为白名单的现实可用性、容差常量
src/abi.js | 36 | ERC20 / OFT / TransactionValueHelper 三组最小 ABI | 调用面是否足以支撑校验
index.js / bare.js | 35 / 17 | 导出与 Bare 运行时垫片 | 无逻辑
types/*.d.ts | 235 | tsc 产出的声明 | 与实现是否一致

两条执行路径是本轮结构主线：

- 标准账户路径：SDK 只发一笔 oftTx（value 为跨链费），代币授权由调用方事先完成，SDK 不校验、不撤销。
- ERC-4337 路径：SDK 组装 approve（或先归零）→ helper.send → revoke 的原子批次，代币授权由 SDK 创建。

两路径的安全假设完全不同，而第三、四章的全部问题都出现在「假设没被强制」的位置。

### 3.2 信任边界

输入 | 来源 | SDK 是否校验 | 实际假设
---|---|---|---
targetChain | 调用方 | 仅校验是否在 BLOCKCHAINS 内 | 与用户真实意图一致
dstEid | 调用方，可选 | 完全不校验 | 与 targetChain 不冲突
oftContractAddress | 调用方，可选 | 4337 路径校验 token()，标准路径零校验 | 指向诚实 OFT
token | 调用方 | 4337 路径经 helper.token() 与 oft.token() 间接约束 | 是真实被桥代币
recipient | 调用方 | 按 targetChain 的 VM 类型校验格式与零地址 | 与真实目的地一致
amount | 调用方 | BigInt 化，无上下界 | 用户确认过的数量
provider（RPC） | 调用方注入 | 无 | chainId 与 eth_call 结果真实
transactionValueHelper | 仓库配置 | 无 | 链上部署与配置一致

一句话：SDK 信任 RPC、信任调用方参数、信任被调用合约的自述，唯独没有信任自己手里的配置表。

### 3.3 取证环境

- 工作副本：<REDACTED_PATH>/publish/m1-workcopy，由原仓库复制而来（排除 .git），依赖以 npm ci 装入 719 个包，全部落在副本内。
- 原仓库全程只读，未在其中创建任何文件。
- PoC：poc/m2-validation.mjs（7 条用例，逐条打印交易结构与账户状态）、poc/cvss.mjs（评分计算）。
- 运行：副本根目录执行 node poc/m2-validation.mjs，退出码 0 表示 7 条全部复现。桩 provider 按 selector 路由到 AbiCoder 固定返回值，桩账户记录待签名交易而不广播。

---

## 4. 漏洞详情

### 4.1 F1 跨链目的地错配

严重度：高危。CVSS 3.1 基础分 8.1（AV:N/AC:L/PR:N/UI:R/S:U/C:N/I:H/A:H）。

代码位置：src/usdt0-protocol-evm.js:519（sendParam 构造），484 至 512（收款地址编码分支），478 至 527（_buildOftSendParam 全函数）。

描述：_buildOftSendParam 先按 targetChain 选择收款地址的编码方式并做对应 VM 的格式校验，再在返回对象的 dstEid 字段写入 dstEidOverride ?? BLOCKCHAINS[targetChain].eid。也就是说，收款地址走的是 targetChain 的语义，消息目的地走的是 dstEid 的语义，两者之间没有任何一致性检查。调用方只要提供 dstEid，就能让一个「格式完全合法」的收款地址被投递到另一条链。

具体编码差异使问题从「误链」升级为「销毁」：

- targetChain 为 solana 时，收款地址被解码为 32 字节并原样作为 to；若 dstEid 指向 EVM 链，EVM 侧 OFT 取 to 的低 20 字节作为地址，得到一个由 solana 公钥后 20 字节派生的、无人持有私钥的地址。
- targetChain 为 ton 时同理，32 字节 raw hash 的低 20 字节成为 EVM 地址。
- targetChain 为 EVM 时，to 为左补 12 个零字节的 20 字节地址；若 dstEid 指向 solana，则得到一个以 12 个零字节开头、不可能对应有效链上账户的 32 字节公钥，消息或被拒收或滞留。
- 同为 EVM 的目标链之间，资金落到同一私钥下的另一条链，若收款方为交易所充值地址或合约，等同丢失。

PoC 逻辑（用例 A1、A2）：

    A1：targetChain=solana，recipient=合法 base58 公钥，dstEid=30101
        解码 sendParam 得到 dstEid=30101、to=0x7e8c...06f2
        EVM 侧派生地址 = 0x7f209b8242ee52aaf131facd88d0ea2c6d0b06f2（无私钥持有者）
        SDK 未抛错，交易直接交给账户签名

    A2：targetChain=arbitrum，dstEid=30101，不传 oftContractAddress
        自动解析出 ethereum 的正牌 OFT，approve 合法、报价真实
        sendParam.dstEid=30101，to=左补零的 20 字节地址
        链上只留一条正常的 OFTSent 事件，事后无法从链上区分用户意图

CVSS 指标说明：AV:N（经 SDK 参数远程可达）、AC:L（覆盖一个可选参数即可）、PR:N（无需权限）、UI:R（受害者须签名）、S:U、C:N、I:H（资产被转移到非预期目的地）、A:H（跨 VM 分支为永久不可用）。若集成方实现无交互签名（会话密钥、自动化桥接），同一向量为 9.1。

根因判定：校验锚点错误。安全属性「收款地址属于目标链」只对 targetChain 成立，而真实目的地是 dstEid。

### 4.2 F2 标准账户路径 OFT 自证缺失

严重度：高危。CVSS 3.1 基础分 8.1（AV:N/AC:L/PR:N/UI:R/S:U/C:N/I:H/A:H）。

代码位置：src/usdt0-protocol-evm.js:347 至 352（自定义 OFT 直接实例化）、417 至 425（bridgeFee 写入 tx.value）、202（唯一金额闸门）、169 至 209（bridge 全函数）。

描述：三个缺失叠加。

其一，标准账户路径对 oftContractAddress 不做任何校验：既不读 token()、也不与 config.js 中 25 条链的合约键值比对。同一文件里 4337 路径有该校验，标准路径没有，属于覆盖面不均。

其二，跨链费的数额直接取自该合约的 quoteSend 返回值，并原样写进 oftTx.value。即待签名交易的金额由被调用合约决定。

其三，唯一的金额闸门是 202 行的 this._config.bridgeMaxFee !== undefined 条件比较。构造函数默认 config 为 {}，README 的快速上手也不配置该项，因此默认配置下不存在任何上限。

三者合成一个干净的原始能力：任意合约可让 SDK 构造一笔把用户全部原生余额打给它的交易，data 为 send(...) 的编码。若该合约同时被用户 approve 过（README 的「自定义合约地址」示例正是先 approve 再传该地址），还会追加可转移的代币额度。

PoC 逻辑（用例 A3、A4、A5）：

    A3：oftContractAddress=桩合约，其 quoteSend 返回 5e18，未配置 bridgeMaxFee
        tx.to    = 0x00000000000000000000000000000000deadbeef
        tx.value = 5000000000000000000 wei（5 个原生币）
        bridge() 未抛错，交易交给账户签名
        金额约束只剩下账户余额

    A4：同一调用，显式配置 bridgeMaxFee=1e18
        抛 Exceeded maximum fee cost for bridge operation，发出交易数 0
        证明闸门本身有效，问题在默认关闭

    A5：桩合约 token() 返回与入参不同的地址（0x...0001 对 USDT 主网地址）
        bridge() 仍然成功
        证明标准路径完全没有 token 一致性校验，#66 的修复未覆盖此路径

CVSS 指标说明：与 F1 同向量同值。配置了 bridgeMaxFee 的集成本条不成立，此时只剩「上限由调用方自行设定」的配置风险，不单独计分。

根因判定：把「合约地址可信」与「费用数额可信」两件事同时外包给了被调用合约，而唯一兜底是可选的本地配置。

### 4.3 F3 4337 路径 helper 授权被劫持

严重度：高危。CVSS 3.1 基础分 8.1（AV:N/AC:L/PR:N/UI:R/S:U/C:N/I:H/A:H）。仅按本次桥接额度计影响时为 6.5。

代码位置：src/usdt0-protocol-evm.js:361 至 367（oft.token() 一致性校验）、408 至 414（helper.send 的 _oft 参数）、546 至 550（helper.token() 校验）、187（批次组成）。

描述：4337 路径的校验链只有两条，且都以被校验对象的自述为权威。第一条读 oftContract.token()，第二条读 config 里真 helper 的 token()。后者可信，前者可伪造：攻击者合约让 token() 返回源链真实 USDT 即通过。

随后 408 至 414 行把 helper.send 的第一个参数 _oft 写成 oftContract.target，该值完全来自调用方。helper 会按自己的实现把用户额度划走，并把这个地址当作官方 OFT 继续处理。

helper 的语义由 OpenZeppelin 2025-11-03 的公开审计给出了确切描述：send 的入参含 _oft 地址且由调用方指定；合约把 amountLD 从调用方划入自身、对 _oft 授予额度、随后代付原生费并调用 _oft.send。该审计的备注「Unspent Token Approvals Could Lead to Delayed Transfers」原文即指明，由于 OFT 地址由用户提供，恶意用户可提供一个不立即花费额度的合约，把转移推迟到预期流程之外，建议末尾显式撤销授权；该条状态为已确认未修复。换言之 helper 不做白名单，把信任完全外包给调用方，而 SDK 恰好把这个入参直接开放。

关键的机制细节：SDK 在批次末尾附带的 revokeTx 撤销的是「用户对 helper」的授权（187 行），无法撤销 helper 对第三方合约的授权。所以用户额度归零之后，攻击者仍可凭 helper 授予的额度把钱提走。

PoC 逻辑（用例 A6，桩按上述审计语义模拟 helper）：

    batch 长度            : 3（approve, helper.send, revoke）
    approveTx.to          : 真实 USDT 主网地址
    approve spender       : config 里的真实 helper
    approve amount        : 1000012（桥接额 1000000 加 1.2 倍手续费 10）
    helper.send 的 _oft   : 0x00000000000000000000000000000000DeaDBeef（攻击者合约）
    通过的校验             : oft.token()==token、helper.token()==token、手续费上限、revoke 已附带
    [helper 执行后] 用户=3999988 helper=1000012 攻击者=0
    [helper 执行后] helper 对攻击者的残留授权=1000000
    [攻击者迟后提取] 用户=3999988 helper=12 攻击者=1000000

即：一笔「全部校验通过」的桥接，把用户的代币授权交给了一个非 OFT 合约，并在授权撤销之后被提走。

CVSS 指标说明：与 F1、F2 同向量。若只计本次桥接额度（I:H/A:N）为 6.5 Medium；无交互签名时为 9.1。

根因判定：把不可信合约定性为 OFT 的依据，是不可信合约自己的返回值。正确依据只能是仓库里现成的配置表，或调用方显式承担的自定义地址语义。

### 4.4 F4 #42 的 allowance 重置保护可被 RPC 绕过

严重度：低危。CVSS 3.1 基础分 3.1（AV:N/AC:H/PR:N/UI:R/S:U/C:N/I:N/A:L）。按 AC:L 计为 4.3。

代码位置：src/usdt0-protocol-evm.js:399 至 406。

描述：主网 USDT 需要「非零到非零授权必须先归零」这一特殊处理。SDK 的重置分支以 provider.getNetwork().chainId === 1n 且 token 等于主网 USDT 地址为条件，chainId 完全来自调用方注入的 RPC。把同一套参数交给一个自报 chainId 为 42161 的 provider，重置分支就静默消失。

后果是可用性：主网 USDT 的非零到非零 approve 会失败，整笔 userOp 回滚，用户看到的是桥接失败而非真实原因。若集成方使用代理 RPC 或自建节点被污染，表现为持续失败与误导性错误信息。这条不构成盗币路径。

PoC 逻辑（用例 A7）：

    同一 token（主网 USDT）、同一 allowance=5：
    RPC 报 chainId=1      : 长度 4 | approve(spender,0) -> approve(spender,1000012) -> helper.send -> approve(spender,0)
    RPC 报 chainId=42161  : 长度 3 | approve(spender,1000012) -> helper.send -> approve(spender,0)

CVSS 指标说明：AC:H（需污染 RPC）、A:L（仅影响可用性）、其余同前。

根因判定：判断依据选错。是否归零是代币性质，不是链的性质；把它绑在 RPC 自报的 chainId 上，等于把一个确定性规则交给外部输入。

---

## 5. 历史修复闭环分析

### 5.1 #66（f6dd17e）approve the bridge token that was validated

修复动作：把 approve 的目标从 oftContract.token() 的二次读取改为入参 token，并在传入 oftContractAddress 时校验 oft.token() 等于 token。

评估：方向正确，覆盖面与权威性都不足。三点缺口：

1. 校验的权威是被校验对象自己。token() 是攻击者合约的返回值，A6 已证伪。
2. 只覆盖 4337 路径。标准路径连 token() 都不读，A5 已证。
3. 没有使用仓库里现成的地址集合。config.js 已经有 25 条链的 oftContract / legacyMeshContract / xautOftContract，做集合成员判定成本近乎为零，却没有做。这是全部问题里最省力的修复点。

状态：未闭合，可绕过。建议：以白名单替换自述校验，并在标准路径补齐同一逻辑。

### 5.2 #42（21a2361）reset USDT allowance before approvals on eth mainnet

修复动作：当 chainId 为 1 且 token 为主网 USDT 时，先读 getAllowance，非零则在批次前插入一笔 approve(helper, 0)。

评估：功能可用，判断依据不稳。四点残留：

1. 判定依据在 #66 之后从 oftContract.token() 换成了入参 token，使该判定重新成为调用方可控值；目前靠 helper.token() 等于 token 间接兜住。
2. chainId 取自调用方注入的 RPC（#71 之后甚至允许外部 provider 对象原样复用），A7 已证可静默关闭。
3. 只在主网触发。其它链上同样要求先归零的 USDT 变体不会被处理，表现为 approve 失败。
4. 读 allowance 与打包执行之间存在时间窗，窗口内额度变化会导致整笔 userOp 回滚。

状态：部分闭合，绕过只影响可用性。建议：判定改为按代币能力（维护需要归零的代币列表），并与账户配置里的 chainId 交叉比对。

### 5.3 #67（3a5bbb6）新增 bridgeMaxTokenFee 与末尾 revoke

修复动作：批次从 approve → helper.send 扩为 approve → helper.send → revoke，并新增 tokenFee 上限选项，边界语义为「大于上限才拒」（相等放行，有专测锁定）。

评估：行为本身正确，但保护范围被误读。A6 显示 revoke 确实存在且与批次原子（单 userOp 内 executeBatch，任一 call 失败整体回滚），但它只清理「用户对 helper」这一层授权，不触碰 helper 对第三方的授权，因此无法阻断 F3。此外 bridgeMaxFee 用 >= 、bridgeMaxTokenFee 用 > ，同一函数内两种边界语义并存，属规格不统一。

状态：行为正确，保护范围有限。建议：文档明确 revoke 的覆盖层级；两条上限统一边界语义；把 bridgeMaxFee 改为有默认值。

### 5.4 #49（3125fbb）地址校验

修复动作：为 EVM、solana、ton、tron 四种目标链补格式校验，并增加零地址与 TON workChain 判定。

评估：实现质量好，ton 的 workChain 与 tron 的 0x41 前缀零地址都有专测。但校验锚在 targetChain，而真实目的地是 dstEid，因此被 F1 整体绕过。这不是该提交的失误，而是它补在了错误的坐标上。

状态：对单一参数有效，对组合失效。

### 5.5 闭环矩阵

修复 | 声称覆盖 | 实际覆盖 | 可绕过 | 建议动作
---|---|---|---|---
#66 | 授权对象的 token 一致性 | 仅 4337 路径，且以被校验者自述为权威 | 是（A5、A6） | 白名单化 + 标准路径补齐
#42 | 主网 USDT 归零 | 依赖 RPC 自报 chainId | 是（A7，仅可用性） | 按代币能力判定 + chainId 交叉比对
#67 | 上限与撤销 | 撤销只覆盖用户对 helper 一层 | 不适用（范围有限） | 文档澄清 + 上限边界统一 + 默认值
#49 | 收款地址格式 | 只锚 targetChain | 是（A1、A2） | 与 dstEid 绑定或改由 eid 反查编码

---

## 6. 修复建议

修复顺序按「阻断面 × 成本」排列。P0 四条缺一不可，因为任意一条单独存在都留有可利用路径。

### 6.1 P0-1 dstEid 与 targetChain 交叉校验（对应 F1）

落点：_buildOftSendParam（478 至 527 行），可在函数入口处集中处理。

策略（按推荐度排序）：

方案 A：禁止不一致。dstEid 若提供，必须等于 BLOCKCHAINS[targetChain].eid，否则抛业务错误。改动最小，语义最清晰。

    入口处：
      若 dstEid !== undefined 且 dstEid !== BLOCKCHAINS[targetChain].eid
        抛出「dstEid 与 targetChain 不一致」
      否则 dstEid 使用 targetChain 的 eid

方案 B：以 eid 为唯一真值。复用已有的 _resolveChainKey，先由 dstEid 反查链键，再由该链配置决定 to 的编码方式与格式校验；targetChain 降级为展示字段，不一致时直接拒绝。此法根治「编码依据与目的地分离」，代价是需要改造 484 至 512 行的分支入口。

    入口处：
      chainKey = _resolveChainKey(dstEid ?? BLOCKCHAINS[targetChain].eid)
      若 chainKey 为空 -> 抛「未知目的地 eid」
      若 targetChain 存在且 chainKey !== targetChain -> 抛「不一致」
      后续编码与校验一律按 chainKey 的 type 进行

方案 C：为未来新链保留自定义 eid 时，必须在 config.js 增加 eid 到 (chainKey, vmType) 的白名单条目，并强制 to 的编码与该 vmType 一致；不允许「eid 未知但继续发送」。

配套要求：无论选哪个方案，校验必须发生在构造 sendParam 之前，且错误类型为业务错误而非 TypeError。

### 6.2 P0-2 OFT 地址白名单（对应 F2、F3）

落点：_getBridgeTransactions 的 347 至 352 行（标准路径）与 361 至 367 行（4337 路径），以及新增的私有方法。

策略：

1. 从 config.js 构造源链的合法合约集合：{ oftContract, legacyMeshContract, xautOftContract } 中所有非空值，统一小写后入 Set。
2. oftContractAddress 命中集合才继续；未命中直接拒绝，错误信息指明「非受支持的 OFT 地址」。
3. token 一致性校验保留为第二道，但定位改为「防御配置错误」而非「防御恶意地址」——因为第一道已经挡住了不可信地址。
4. 若产品确需支持自定义地址，把它拆成显式的 advanced 入口（例如单独方法与单独的类型标注），默认 bridge 路径不接受该参数；advanced 入口必须在返回值里标注「调用方自担地址校验责任」，或在构造时要求传入一个校验回调。

    伪代码（标准路径，347 行附近）：
      if (oftContractAddress) {
        if (!this._allowedOftAddresses().has(lower(oftContractAddress))) throw new Error('不受支持的 OFT 地址')
        oftContract = new Contract(oftContractAddress, OFT_ABI, provider)
      } else {
        oftContract = await this._getOftContract(targetChain, token)
      }

    伪代码（集合构造，私有方法）：
      _allowedOftAddresses() {
        cfg = await this._getSourceChainConfiguration()
        return new Set(['oftContract','legacyMeshContract','xautOftContract']
          .map(k => cfg[k]).filter(Boolean).map(a => a.toLowerCase()))
      }

注意：_getSourceChainConfiguration 依赖 provider.getNetwork()，因此该集合同样受 RPC 影响；建议在构造函数里把 provider 的 chainId 与账户配置的 chainId 做一次一致性检查（见 6.6）。

### 6.3 P0-3 helper.send 的 _oft 由 SDK 解析（对应 F3）

落点：408 至 414 行。

策略：_oft 参数不再取 oftContract.target 的透传值，而是取「白名单校验通过的那个地址」——在白名单方案下两者本就相同，但语义从「透传」变为「解析后确认」。若走 advanced 入口，则 helper 路径直接禁用（自定义 OFT 只允许标准账户路径），因为 helper 侧的授权语义无法由 SDK 担保。

    伪代码：
      validatedOft = 白名单命中地址（或自动解析得到的地址）
      oftTx = { to: transactionValueHelper.target, value: 0,
                data: helper.interface.encodeFunctionData('send', [validatedOft, sendParam, fee]) }

附加建议：在文档中明确「SDK 的 revoke 只覆盖用户对 helper 的授权层」，避免集成方误以为撤销即安全。

### 6.4 P0-4 bridgeFee 协议级上限（对应 F2）

落点：202 行与 417 至 425 行。

策略：

1. 为每条链维护一个跨链费的参考上限（例如按该链历史报价的分位数，或按目标 eid 的默认值乘以保守系数），作为硬上限常量写入 config.js。
2. bridgeMaxFee 保留为用户可自定义的「更低」上限，取两者较小值。
3. 当 bridgeFee 超过硬上限时抛业务错误，错误信息带上实际值与上限值，便于集成方排查是报价异常还是配置不当。

    伪代码（202 行附近改写）：
      hardCap = BLOCKCHAINS[sourceKey].bridgeFeeCap
      userCap = this._config.bridgeMaxFee
      cap = userCap === undefined ? hardCap : min(hardCap, userCap)
      if (fee + bridgeFee > cap) throw new Error('跨链费超出上限: ' + bridgeFee + ' > ' + cap)

注意：边界语义统一为「大于才拒」，与 bridgeMaxTokenFee 保持一致（消除 4.3 节提到的规格不一致）。

### 6.5 P1 系列（上线前强烈建议，可与 P0 同批）

1. advanced 参数隔离：oftContractAddress 与 dstEid 在类型层标注为 advanced，默认 bridge 不接受外部输入；README 的示例改为「从配置读取、不要来自用户输入」，并给出反面示例说明。
2. 接口一致性：getSupportedTokens 返回的 token 字段是符号（USDT0 / XAUT0），而 bridge 的 token 入参要求是 ERC20 地址（302 行与全部示例）。二者必须统一，或在发现接口的返回值中同时给出地址字段。
3. 错误语义：439 行与 540 行在判空后仍解引用 configuration.chainId，未知 targetChain 加自定义 OFT 会先撞 519 行的 TypeError。应在参数校验阶段统一抛业务错误。
4. 目的链 gas：extraOptions 为空（实测 Options.newOptions().toBytes() 为 [0,3]），没有为目标链 lzReceive 指定 gas。建议按目标链给出默认 gas 配置，避免消息滞留端点等人工重试。
5. lzTokenFee 被强制归零（381、419 行），并固定以 payInLzToken=false 报价。建议与 OFT 的报价能力对齐，或在不支持时明确报错而不是静默置零。

### 6.6 P2 系列（后续迭代）

1. chainId 一致性：构造时把 provider 的 chainId 与账户配置的 chainId 比对，不一致直接拒绝；_chainId 缓存增加失效条件（当前 332 至 340 行无失效机制，而 #71 允许外部 provider 对象直接进入实例）。
2. 归零判定按代币能力：把「是否需要先归零」做成代币属性而非链属性，覆盖主网 USDT 及其它链上的同类变体（对应 F4）。
3. 最小额与滑点：minAmountLD 由 FEE_TOLERANCE=999n 固定为 0.1%，调用方无法收紧；建议开放 slippage 参数，并对 amount 小于某阈值时拒绝桥接（amount=1 时 minAmountLD 为 0）。
4. 零额与负值：amount=0 会构造出空操作交易并消耗 gas，建议入口处拒绝。

### 6.7 回归测试要求

修复后必须新增以下对抗性用例（现有 54 例无法覆盖，因为它们只验证「给定参数构造出什么交易」，不验证参数自洽）：

编号 | 输入 | 期望
---|---|---
R1 | targetChain=solana，dstEid=30101 | 抛业务错误，不构造交易
R2 | targetChain=arbitrum，dstEid=30101 | 抛业务错误
R3 | 标准路径 oftContractAddress=白名单外地址 | 抛业务错误
R4 | 4337 路径 oftContractAddress=白名单外地址，token() 返回真 USDT | 抛业务错误（关键：不能再被自述值欺骗）
R5 | 标准路径 oftContractAddress=白名单外地址 + 未配 bridgeMaxFee | 抛业务错误（白名单先于费用校验生效）
R6 | bridgeFee 超硬上限 | 抛业务错误，错误信息含实际值与上限
R7 | RPC 自报 chainId 与账户配置不一致 | 抛业务错误
R8 | 白名单内地址的正常桥接（两条路径各一例） | 成功，且 calldata 与当前实现逐字节一致（防回归）

另需保留 54 例全绿作为基线。

---

## 7. 上线前必须修复清单（阻断项）

以下任一项未修复，不得作为正式版本发布。判定标准为「修复 + 对应回归用例通过」。

编号 | 阻断项 | 对应漏洞 | 验收方式
---|---|---|---
B1 | dstEid 与 targetChain 交叉校验（6.1 方案 A 或 B） | F1 | R1、R2 通过；跨 VM 组合不再可构造
B2 | OFT 地址白名单（标准路径 + 4337 路径） | F2、F3 | R3、R4、R5 通过；A5、A6 转为抛错
B3 | helper.send 的 _oft 改为解析后确认（或 helper 路径禁用自定义地址） | F3 | A6 用例中 _oft 恒为白名单地址
B4 | bridgeFee 协议级硬上限，bridgeMaxFee 变可选增强 | F2 | R6 通过；A3 在默认配置下被拒
B5 | README 与 types 中的 advanced 参数警示（文档级阻断） | F1、F2、F3 | 文档评审通过；示例不再把用户输入直接透传
B6 | 54 例既有用例全绿 + R1 至 R8 全绿 | 全部 | CI 报告

非阻断但强烈建议同批修复：6.5 的 1 至 5 项。F4 与 6.6 可进入下一迭代。

---

## 8. 残留风险与后续跟踪

1. 已知限制：F3 的资金归属环节依赖链上实际部署版本。helper 的语义以 OpenZeppelin 2025-11-03 的公开审计为旁证，该审计明确指出 _oft 由用户提供、授权在调用结束后不回滚，并建议末尾显式撤销。本轮不对部署字节码再做核对，故 F3 记为「SDK 侧已定案、资金归属依赖实际部署版本」的残留风险，随本报告一并保留为已知限制。若后续需要收敛该条，需要按链读取 transactionValueHelper 字节码确认三件事：approve 额度是否等于 amountLD；是否在末尾撤销对 _oft 的授权；是否调用 approvalRequired 判断（审计的 PR #87 修复项，各链部署版本可能滞后于该修复）。
2. 25 条链的合约地址全部硬编码在 config.js，无校验和验证、无治理锚点。地址一旦拼错或指向旧部署，SDK 侧不可发现。建议增加启动期的地址校验和检查与版本锚点。
3. RPC 是整条信任链的根。即使完成 P0 全部修复，恶意 RPC 仍可通过伪造 chainId 与调用返回值影响行为（影响面会显著缩小，但不会归零）。建议文档明确「必须使用可信 RPC」，并在构造时做 chainId 交叉校验。
4. legacyMeshContract 这类历史合约键仍参与目标链解析（非 EVM 目标链会优先命中它），其部署状态与权限模型不在本轮范围内，建议单独纳入后续审计。

---

## 9. 附录

### 9.1 复现步骤

    1. 在 publish/ 下复制 09-wdk-usdt0 为独立副本（排除 .git）
    2. 副本内执行 npm ci（719 个包，全部落在副本内）
    3. 副本内执行 npx jest --silent，确认 54 例通过，作为回归基线
    4. 副本内执行 node poc/m2-validation.mjs，确认 7 条用例全部 REPRODUCED、退出码 0
    5. 副本内执行 node poc/cvss.mjs，核对评分
    6. 全部产物只保留在副本与 publish/ 内，原仓库保持零新增文件

### 9.2 PoC 用例索引

用例 | 目标漏洞 | 观察点
---|---|---
A1 | F1 | solana 收款地址投递到 EVM 端，派生地址无私钥持有者
A2 | F1 | 正牌 OFT 下 dstEid 被覆写，链上无异常信号
A3 | F2 | 恶意合约的 quoteSend 决定 tx.value，默认无上限
A4 | F2 | 显式配置上限后拦截，证明闸门有效但默认关闭
A5 | F2、#66 | 标准路径零 token 校验
A6 | F3、#66、#67 | 伪造 token() 通过全部校验，helper 残留授权被迟后提取
A7 | F4、#42 | 仅改 RPC 自报 chainId，归零动作消失

### 9.3 证据文件清单

文件 | 内容
---|---
<REDACTED_PATH>/publish/M0-BASELINE.md | 基线锚定、目录树、污染源排查、隔离自检
<REDACTED_PATH>/publish/M1-THREAT-MODEL.md | 信任边界模型、双覆写攻击面、历史修复穿透、M2 清单
<REDACTED_PATH>/publish/M2-VALIDATION.md | PoC 全文、7 条执行输出、CVSS 指标表、helper 追查
<REDACTED_PATH>/publish/M3-FINAL-REPORT.md | 本文件
<REDACTED_PATH>/publish/m1-workcopy/poc/m2-validation.mjs | 可执行 PoC（239 行）
<REDACTED_PATH>/publish/m1-workcopy/poc/cvss.mjs | 评分计算脚本

### 9.4 外部参考

- OpenZeppelin，USDT0 Transaction Helper 审计，2025-11-03
- 被审仓库 Everdawn-Labs/usdt0-oft-contracts（含 TransactionValueHelper.sol 与 OwnableOperators.sol）
- WDK 官方文档，Bridge with ERC-4337 指南（对 helper 批次、token 一致性校验、主网 USDT 归零流程的描述）

以上资料仅用于确认 helper 的链上语义，SDK 侧结论全部来自本仓库代码与本地可执行 PoC。

---

## 10. 隔离与脱敏声明

- 全部产出限于 <REDACTED_PATH>/publish/ 与其下的 m1-workcopy 副本。原仓库 09-wdk-usdt0 全程只读：本轮结束后 git status 仍为 ## main...origin/main，git diff 为空，HEAD 仍为 9c2028f1d01c5311e5ee33f9216ea8d7339e4b92，目录内无新增文件。
- 未执行任何 Git 写操作（commit、push、checkout、switch、fetch、pull、merge、rebase、stash、tag、add、rm、clean 一律未执行），仅使用 rev-parse、status、log、show、ls-files、diff 等只读子命令。
- 禁区未触碰：my-audit-portfolio 与 01 至 08 各项目目录未进入、未列出、未读取。
- 脱敏：所有本地绝对路径记为 <REDACTED_PATH>；不含私钥、助记词、API Key、真实 RPC 地址；桩地址统一使用 0x000...deadbeef 这类明显占位值；链上合约地址仅保留少量公开地址用于说明桩路由与路径，未批量抄录 25 条链的地址表。
- 格式：全文纯文本明文，未使用三反引号代码块，未使用折叠标签；代码与命令以四空格缩进呈现。
