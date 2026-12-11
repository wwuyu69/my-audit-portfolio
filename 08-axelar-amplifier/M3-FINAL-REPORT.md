# axelar-amplifier 最终审计报告

## 0. 报告元信息

审计对象：axelarnetwork/axelar-amplifier
审计基线：commit 6215efe581f6a88abe9cb0ef88eb7a995d0f6fa0，分支 main，标签锚点 multisig-v2.4.3-2-g6215efe5
代码规模：423 个 .rs 文件，83,874 行；17 个 CosmWasm 合约、27 个公共库、2 个链下守护进程
报告日期：2026-12-12
证据等级：静态代码审查 + 算术等价复现（已执行）；Rust 测试已编写未执行；合约未编译（原因见附录 5.1）

---

## 1. 执行摘要

### 1.1 整体判断

这套系统的密码学与状态机实现是干净的。我逐条核对了阈值的构造约束、计票的四道守卫、签名会话的权重去重、消息的幂等与单向状态迁移，没有找到可被外部地址直接触发的伪造、重放或双花路径。M1 里我最担心的几个点，有一半在 M2 被证伪（改票污染、低阈值配置、同 ID 覆盖、payload 校验消耗消息），这部分我不打算凑数写进报告。

真正的问题集中在**写入侧的授权边界**。协议把"谁有资格定义签名集合"这件事，交给了一个不做任何校验的写入函数；把"跨链签名的域边界"交给了一个不做任何语义校验的实例化参数。两处都属于"正确的实现依赖操作者的纪律"，而不是"错误的实现"。一旦部署链条上某个环节失守，密码学层不会拦住任何东西，因为它只负责验证"某个集合的多数成员签了这 32 字节"，不负责判断这个集合、这个域是否合法。

### 1.2 问题统计

| 定级 | 数量 | 编号 |
|---|---|---|
| Critical | 0 | — |
| High | 1 | F-M2-02 |
| Medium | 3 | F-M2-01、F-M2-04、F-M2-03 |
| Low | 1 | F-M2-05 |
| 结构性风险（不打分） | 1 | F-M2-06 |
| 已排除的误报 | 4 | 见附录 5.3 |

CVSS 3.1 基线分数：7.1 / 6.1 / 5.3 / 4.1 / 2.8。

### 1.3 结论

不具备"代码层零缺陷即上线"的资格。F-M2-02 与 F-M2-01 这两条，只要部署链条上有人犯错或某个授权合约被替换，后果就是跨链消息伪造；而这两处当前都没有任何运行期告警。我的建议是：先把第 4 节列出的三条硬性修复做掉，再谈上线；其余两条可以带风险上线，但必须进部署自检清单。

---

## 2. 详细漏洞详情

### 2.1 F-M2-02：RegisterVerifierSet 接受任意集合，无来源校验

**定级：High / CVSS 3.1 7.1**
向量：AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:H/A:H

**描述。** multisig 合约是协议里唯一持有"签名集合"与"阈值"的地方，它决定了什么样的签名组合算数。集合的写入入口 RegisterVerifierSet 只做一次存储写入，不校验入参的成员、权重、阈值、时间戳是否来自任何可信来源，也不校验写入方是否有资格定义集合内容。权限检查只回答"你是不是被授权的调用者"，不回答"你送来的这个集合是不是真的"。

同类函数都有自证或前置校验：register_pub_key 要求调用者用自己的私钥签自己的地址，start_signing_session 至少校验 killswitch 与集合存在性。唯独集合写入是裸的。而且这个函数连事件都不发，返回的是空响应，事后审计看不到"谁在什么时候写了什么集合"。

**受影响代码位置。**
contracts/multisig/src/contract/execute.rs:135-145，函数体仅一次 VERIFIER_SETS.save
contracts/multisig/src/msg.rs:41-42，权限声明为 Elevated 或 Specific(authorized)
contracts/multisig/src/contract/execute.rs:16-73，会话建立只校验集合存在，不校验集合来源
contracts/multisig/src/msg.rs:50-57，AuthorizeCallers 的注释已明写"仅用于抢救故障 prover"，说明维护者知道这条授权面是敏感的

**PoC / 复现逻辑。** 攻击者取得一个被授权的 caller 之后，按下列顺序即可让协议为他的密钥背书：

第一步，构造集合：signers 里放自己的地址与自己持有的公钥，weight 填一个极大值，threshold 填 1，created_at 填当前高度。

第二步，调用 RegisterVerifierSet 写入该集合。此步无凭据要求、无格式校验、无事件，直接落库。

第三步，调用 StartSigningSession，verifier_set_id 传上一步得到的 id，msg 传任意 32 字节 digest，chain_name 传目标链。函数只检查集合是否存在，不检查它是否为当前集合、是否来自轮换确认。

第四步，用自己的私钥对该 digest 签名并 SubmitSignature。签名验证通过，权重 1,000,000 大于阈值 1，会话状态转为 Completed，产出签名集合。

第五步，把签名与 executeData 交给任意中继器提交到目的链。

决定成败的是第五步之后：目的链网关按自己存储的 signer set 验签，不会因为 Axelar 侧写入就跟随。因此单纯利用的既成后果是两条——签名会话被污染，以及真实 prover 的集合被覆盖导致合法签名全部失效（一条干净的拒绝服务窗口）。要升级为消息伪造，还需要轮换确认流程同步被污染，让目的链认下这个集合。

**触发前提。** 三种之一：授权 prover 合约被替换或失陷；AuthorizeCallers 被误用把任意合约列入白名单；admin 或 governance 私钥失陷。三者都属于"部署链条失守"，而非远端无凭证可达，这是我给 AC:H 而非 AC:L 的原因，也是我把它定 High 而非 Critical 的原因。

**影响判定。** 完整性高（可让协议接受攻击者控制的签名集合，进而影响目的链执行），可用性高（覆盖真实集合即让合法签名失效），机密性无直接影响。跨域评分（S:C）的理由是：受损组件是 Axelar 上的 multisig，受影响组件是目的链网关，二者属于不同的安全权威域，不共享同一套访问控制。

### 2.2 F-M2-01：prover 的 domain_separator 无任何语义校验

**定级：Medium / CVSS 3.1 6.1**
向量：AV:N/AC:H/PR:H/UI:N/S:C/C:L/I:H/A:N

**描述。** 协议把跨链签名的域边界压在一个 32 字节的实例化参数上，而这个参数从解析到入库没有任何语义层面的把关。签名会话签的是裸 digest，chain_name、verifier_set_id、session_id 都只作为会话元数据存在，不进签名原文。也就是说，签名的有效性只证明"某个集合的若干成员签了这 32 字节"，至于这 32 字节属于哪条链、属于哪个集合世代，完全由 prover 的 payload digest 与各 chain-codec 的编码约定保证。domain_separator 就是这套约定里唯一由外部注入的变量。

**受影响代码位置。**
contracts/multisig-prover/src/contract.rs:50，domain_separator 原样入库
contracts/multisig/src/signing.rs:13-39，会话结构里 chain_name 与 verifier_set_id 不参与签名
contracts/multisig/src/signing.rs:57-78，验签只针对 session.msg
contracts/multisig-prover/src/contract.rs:185、:386、:746，三处测试夹具都写 domain_separator 全零，等于把"全零可接受"固化进了测试基线

**防御现状核查。** 我按你要求的三个维度逐条查了：非零校验没有；跨实例唯一性校验没有，没有任何注册表或比对逻辑；格式校验只有 serde hex 的长度约束（能解出 32 字节即可），不检查语义。也就是说，把 separator 写成全零、或在两条目的链上复用同一个值，合约不会报错、不会告警、不会留下可供事后核查的事件。

**PoC / 复现逻辑。** 部署方在 ethereum 与 avalanche 两个 prover 上使用同一个 separator（或都用全零）。两条链的 payload digest 因此落入同一个域。在 ethereum 侧收集到的阈值签名，若 avalanche 侧存在接受同一 digest 的执行路径，即可复用。此条不构成独立可利用漏洞，它是跨链重放的必要非充分条件，需要与目的链侧的执行路径缺陷叠加才能闭环。我把它定 Medium 而不是 High，正是因为缺了这最后一块拼图，而目的链网关源码不在本仓库内。

**影响判定。** 完整性高（域分离失效是可重放的直接前提），机密性低（可能泄露跨链消息结构），可用性无直接影响。

### 2.3 F-M2-04：确认深度无下限，Some(0) 合法

**定级：Medium / CVSS 3.1 5.3**
向量：AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:H/A:N

**描述。** ampd 在读取源链事件时依赖运营方配置的确认深度。代码对"缺失"有一处到位的防御：ConfirmationHeight 模式下不给值会硬报错并拒绝启动。但对"给了一个错的值"没有任何防御——u64 字段接受 0，也不存在按链的硬下限，更没有与链的最终性策略做一致性校验。另有一处死默认：RPCFinalizedBlock 模式下缺失时兜底为 1，而注释自己承认该值在此模式并不使用，属于误导性写法。

**受影响代码位置。**
ampd-handlers/src/bin/evm/main.rs:38，confirmation_height 为 Option u64
ampd-handlers/src/bin/evm/main.rs:117-121，ConfirmationHeight 缺值硬报错（有效防御）
ampd-handlers/src/bin/evm/main.rs:122，RPCFinalizedBlock 模式 unwrap_or(1)（死默认）
ampd-handlers/src/bin/evm/error.rs:10-11，MissingConfirmationHeight 错误定义

**PoC / 复现逻辑。** 运营方在 ConfirmationHeight 模式下把值写成 0 或 1。ampd 在事件所在块尚未获得足够确认时就投出 Vote。源链发生重组时有两种结局：被投票的 ContractCall 从链上消失或内容变更，而投票结论已经写进 poll，目的链最终执行一条源链上并不存在的消息；或者合法消息因事件消失被判 FailedOnChain，而 voting-verifier 对 FailedOnSourceChain 不再重投（contracts/voting-verifier/src/contract/execute.rs:136-144），该消息永久失效。

**影响判定。** 完整性高（可执行不存在的消息），可用性中（合法消息永久失败），机密性无。触发需要运营配置错误，故 AC:H、PR:H。

### 2.4 F-M2-03：StartSigningSession 不校验集合是否为当前集合

**定级：Medium / CVSS 3.1 4.1**
向量：AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:L/A:L

**描述。** 签名集合在 multisig 里只写不删，没有"当前集合"指针，也没有过期或失效标记。会话建立时接收调用方传入的任意 verifier_set_id，不比较它是否为当前集合，也不记录它属于哪一代。结果是：轮换之后，旧集合仍能驱动新的签名会话。

**受影响代码位置。**
contracts/multisig/src/contract/execute.rs:16-73，会话建立流程
contracts/multisig/src/contract/execute.rs:139-142，集合存储只增不删
contracts/multisig/src/signing.rs:13-21，会话结构记录 verifier_set_id 但不校验其时效

**PoC / 复现逻辑。** 任一被授权的 caller 在集合轮换后仍传入旧的 verifier_set_id，会话照常建立，旧集合的成员照常可以签名。在目的链尚未完成轮换的过渡窗口里，这些签名甚至会被网关接受——这本身是设计上的过渡语义，但当旧密钥因主动轮换（怀疑泄露）而下线时，它仍然具备签名能力，就与轮换的目的相悖。同时它让"某条消息由哪一代集合签署"这件事在链上不可判定，事后追责缺一环。

**影响判定。** 完整性低，可用性低。已核对的反向证据是：集合 id 覆盖了 threshold 与 created_at（contracts/multisig/src/verifier_set.rs:49-69），所以 RegisterVerifierSet 的覆盖写入不会静默替换掉阈值不同的集合，这条假设被排除。

### 2.5 其余两条

F-M2-05，过期比较符不一致，Low / CVSS 3.1 2.8，向量 AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:L/A:N。poll 侧用 block_height 大于等于 expires_at 判定过期（packages/axelar-wasm-std/src/voting.rs 的 cast_vote），签名会话侧用 expires_at 小于 block_height 判定未过期（contracts/multisig/src/signing.rs:64-68）。同一高度上，poll 拒绝投票而 multisig 接受签名。已执行的等价复现确认了这一不对称。影响是审计口径不一致，极端时序下签名参与晚于投票截止。

F-M2-06，路由身份即验证，结构性风险，不打 CVSS 分。gateway 用 info.sender 是否等于 config.router 一句判断，决定这批消息要不要查验证状态（contracts/gateway/src/contract.rs:76-78、contracts/gateway/src/contract/execute.rs:31-44）；router 侧只校验来源网关已注册、方向未冻结、ID 格式三项（contracts/router/src/contract/execute.rs:174-205）。我核查了可达性：gateway 的 CONFIG 只有 instantiate 一处写入，全合约无 admin、无 config 更新变体、无 killswitch，migrate 是空实现且带版本守卫，因此这条路径要成立必须经治理面改写 router 地址或替换 router 合约。它不是代码缺陷，是部署时的信任委托。真实危险在于与"配置不可变"叠加：一旦 instantiate 写错地址，没有运行期手段纠正。

---

## 3. 修复建议

### 3.1 F-M2-02 的修复（优先级最高）

方案一，来源绑定。给 RegisterVerifierSet 增加 poll_id 入参，函数内部向 voting-verifier 查询该 poll 的确认结果，只接受 SucceededOnSourceChain 的集合；查不到、未结束、结果为 Failed 一律拒绝。

方案二，快照比对。以 service_registry 当前的活跃集合为准，逐字段比对成员地址、公钥、权重与数量，任何差异直接拒绝写入，并给出差异明细。

方案三，防回滚。拒绝 created_at 小于当前存储集合的写入，避免用旧集合覆盖新集合。

方案四，可观测性。写入成功时发出事件，携带完整集合内容、写入方、以及凭据（poll_id 或 registry 快照高度）。当前返回空响应等于放弃了审计线索。

四个方案不互斥，我建议一加三加四一起上，成本不高，收益是把这条从"需要信任写入方"变成"写入方必须自证"。

### 3.2 F-M2-01 的修复

实例化时断言 separator 非全零，并拒绝与已登记 separator 重复。coordinator 侧维护一份已用 separator 的注册表，注册时校验唯一性。把 separator 写入实例化事件，供事后核查。更彻底的做法是把 chain_name 直接纳入 codec 的 payload digest 计算，让域绑定不再依赖一个可配置参数。

### 3.3 F-M2-04 的修复

解析期断言确认深度大于等于 1；按链名维护硬编码的最小安全深度（EVM 主网类不少于 12，L2 按桥的设计定），配置值低于下限即拒绝启动；去掉 RPCFinalizedBlock 分支里那个不使用的兜底值，改为显式说明该字段在此模式被忽略。

### 3.4 F-M2-03 的修复

在 multisig 中维护当前集合 id 指针，随轮换更新；StartSigningSession 只接受当前集合或直接前驱，其余一律拒绝；会话结构增加集合世代字段，事件中输出，让"哪一代签的"可追溯。

### 3.5 F-M2-05 的修复

统一过期语义。建议 poll 与 session 都用大于等于拒绝，或至少在两侧注释里写明差异并说明理由，避免后续维护者误改。

### 3.6 F-M2-06 的防护策略

代码不动，改部署流程：把 gateway.config.router 与 router.chain_endpoints 中对应链的网关地址做双向一致性校验，写成部署后自检脚本，任何一个不匹配就阻断上线。instantiate 时显式设置合约 admin，否则迁移通道永久关闭，配置错误将不可修复。

---

## 4. 上线前必须修复清单

硬性阻断项，三条，未完成不建议上线：

第一条，F-M2-02，RegisterVerifierSet 加来源校验（poll 凭据或 registry 快照比对）并补事件。理由：它是唯一能让攻击者用自己的密钥替换协议签名集合的入口，且当前完全无防护、无告警。

第二条，F-M2-01，domain_separator 加非零校验与唯一性注册。理由：跨链域分离一旦失效，所有上层密码学校验的语境假设都不再成立，且这类错误在部署时不会暴露。

第三条，F-M2-04，确认深度加下限与按链硬编码最小值。理由：配置错一个数字就能让已投票的消息在重组后消失，属于典型的"低成本高后果"配置缺陷。

可带风险上线但必须进部署自检清单的，两条：

第四条，F-M2-03，集合世代校验。建议排进下一个迭代，作为轮换流程的加固项。

第五条，F-M2-06，router 与 gateway 地址的双向一致性自检脚本，以及 instantiate 时显式设置 admin。

另有 F-M2-05 一条低危，可随任意一次发版顺手对齐。

---

## 5. 附录

### 5.1 环境限制

本机不具备 Rust 编译能力，原因有两层。第一层是没有 C 工具链：link.exe、gcc、clang 均不存在，vswhere 缺失，因此即便装好 rustup 也无法链接任何二进制。第二层是内网吞吐限制：rustup 安装目录隔离在仓库外的 _audit-env（565 MB），经历了下载截断、安装中断、重试超时三种失败，最终 stable-x86_64-pc-windows-msvc 只落地了 cargo.exe，rustc.exe 始终缺失，rustup run stable rustc --version 报 missing manifest in toolchain。

因此本报告不含任何编译产物、不含任何合约执行结果。所有结论的证据来源是：源码逐行阅读，加上一份已执行的算术等价复现。Rust 测试代码（10-tests 下三个文件共 10 个用例）已编写完毕但未编译，文件内已标注两处需按 crate 版本微调的位置。

### 5.2 Python 等价复现说明

为了在无编译环境里给出可执行证据，我把五处关键语义逐行镜像成了 Python：Threshold 与 MajorityThreshold 的构造约束（packages/axelar-wasm-std/src/threshold.rs）、Snapshot 的法定人数向上取整（snapshot.rs）、WeightedPoll 的投票守卫与结算（voting.rs）、签名会话的权重去重与过期判定（contracts/multisig/src/signing.rs）、集合 id 的哈希输入（contracts/multisig/src/verifier_set.rs）。

镜像时严格对齐了整数除法、取整方向与比较符，没有做任何语义简化。执行结果写入 20-evidence/m2-arithmetic-replica.txt，共六组判读，覆盖 40 余个断言点。关键结论：低阈值与退化阈值在构造期即被拒；法定人数向上取整，总权重为 1 时退化为单点决策；投票的到期、票数、重复投票、重复结算四道守卫全部有效；consensus 的唯一性依赖"阈值大于 50%"这个不变量，而代码未显式断言该前提；poll 与 multisig 的过期比较符不对称；集合 id 绑定 threshold 与 created_at。

需要说明这种方式的边界：它证明的是"这些表达式在给定输入下的行为"，不是"这些函数在链上执行时的行为"。存储布局、Gas 消耗、跨合约调用的实际效果都不在复现范围内。

### 5.3 已排除的误报

改票或补票污染已结算结果：排除。cast_vote 具备 NotParticipant、PollExpired、InvalidVoteSize、AlreadyVoted 四道守卫，finish 二次调用报 PollNotInProgress。等价复现 T3 全部重现。

低阈值可配置：排除。MajorityThreshold 在构造期强制大于 50%，1/2、50/100、3/7 全部被拒。等价复现 T1。

同 cc_id 不同内容覆盖 outgoing 消息：排除。contracts/gateway/src/state.rs:58-67 的 MessageMismatch 分支拦截，测试用例已覆盖。

payload 校验失败会消耗消息：排除。mark_as_executed 的 validate 在写入 Executed 之前执行，失败即返回，状态仍为 Approved（contracts/axelarnet-gateway/src/state.rs:128-143）。

### 5.4 未覆盖范围

目的链侧执行路径（EVM 网关合约、external-gateways）不在本仓库，F-M2-01 的最终影响无法闭环。

service_registry 的注册、权重、退出语义未展开，而它正是 F-M2-02 里授权 prover 的源头，下一轮应优先补。

四条 chain-codec 编码路径的逐字节域绑定未核，只做了结构与 id 层面的验证。

rewards 合约仅作为事件消费者出现，未审。

TEE 与外部桥接（sui-gateway、xrpl-types）只做了接口级阅读。

### 5.5 证据索引

publish/M1-THREAT-MODEL.md，10 条信任边界的可控性判定、8 类攻击面、38 条验证清单
publish/M2-VALIDATION.md，TOP 3 验证过程、配置防御专项、5 条定级的完整推导
10-tests/tm-gateway-and-axelarnet.rs，5 个用例
10-tests/tm-threshold-and-quorum.rs，3 个用例
10-tests/tm-poll-lifecycle.rs，7 个用例
10-tests/arithmetic-replica.py，等价复现源码
20-evidence/m2-arithmetic-replica.txt，等价复现执行输出
00-m0/BASELINE.md，基线记录
00-m0/CONTAMINATION.md，污染源清点
