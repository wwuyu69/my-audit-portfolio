# M1 威胁面分析：跨链信任边界与攻击面

- 基线：commit `6215efe581f6a88abe9cb0ef88eb7a995d0f6fa0`（`main`，`multisig-v2.4.3-2-g6215efe5`）
- 范围：`contracts/*`（17 个合约）、`packages/*`（27 个库）、`ampd`、`ampd-handlers`、`packages/ampd-proto/proto-files/ampd/v1/ampd.proto`
- 方法：源码通读 + 权限声明逐条比对 + 状态机推演。未构建、未执行测试（本机无 Rust 工具链，见 M0 记录），所有结论标注为「代码事实」或「待验证假设」

---

## 0. 一句话信任假设

**整条 GMP 路径的可信性，最终只锚定在一件事上：Axelar 上的 `service_registry` 记录的验证者集合权重，加上目的链网关对「当前签名集合」的认定。** 只要这两者之一被改写，其余所有密码学校验、轮询、签名会话都只是在为攻击者的消息背书。

---

## 1. 完整路径与信任边界

### 1.1 四段路径

```
[源链]
 用户合约 ──callContract──> 源链网关（EVM Solidity / 非 wasm 侧）
                                │  emit ContractCall(cc_id, payload_hash)
                                ▼
                       外部 RPC 节点 ──> ampd（每个验证者一个实例）
                                │  读收据、验事件、等确认深度
                                ▼
[Axelar 链]
  ampd ──Vote──> voting-verifier（WeightedPoll：按权重计票）
                                │  QuorumReached(SucceededOnSourceChain)
                                ▼
  gateway.RouteMessages ──> router ──> 目的链 gateway.RouteMessages
                                │
  multisig-prover.ConstructProof ──> chain-codec 编码 ──> multisig.StartSigningSession
                                │  验证者各自 SubmitSignature（阈值 = 权重之和）
                                ▼
                          relay / 中继器（链下、可替换）
                                ▼
[目的链]
  目的链网关校验签名 + 防重放（executeData 里的命令批）──> 目标合约 Execute
```

`ampd` 与 Axelar 节点之间是 gRPC：`BlockchainService.Subscribe` / `Broadcast` / `ContractState`（见 `packages/ampd-proto/proto-files/ampd/v1/ampd.proto:101-194`），签名走 `CryptoService.Sign`，对 `keccak256(msg)` 用 `KeyId` 指定的密钥签（同文件 `:197-219`）。这一层意味着：**ampd 进程 + 本地签名服务 = 一个验证者的全部权力**。

### 1.2 边界清单（可控性判定）

| # | 边界 | 谁掌握 | 可信度 | 代码依据 |
|---|---|---|---|---|
| B1 | 源链事件真实性（`ContractCall` 是否真被发出） | 源链本身 + 外部 RPC 节点 | **外部可控**：RPC 可撒谎、可重放旧收据、可延迟 | `ampd-handlers/src/bin/evm/gmp/handler.rs:77-90`、`:128-140` |
| B2 | 源链确认深度 | 部署配置（finalization 模式） | **配置决定**：无 finality flag 时 `confirmation_height` 缺省为 1 | `ampd-handlers/src/bin/evm/main.rs:117-136` |
| B3 | 投票权重与法定人数 | `service_registry` 的 `active_verifiers` 快照 | **链上可信，但快照时刻由调用者决定** | `contracts/voting-verifier/src/contract/execute.rs:345-364` |
| B4 | 单验证者签名 | ampd 进程 + `CryptoService` | **外部可控**：任一验证者主机失陷即等于该权重失陷 | `ampd.proto:197-219` |
| B5 | 签名阈值与集合内容 | `multisig` 的 `VERIFIER_SETS` | **由写入方决定**：`RegisterVerifierSet` 直接覆盖 | `contracts/multisig/src/contract/execute.rs:135-145` |
| B6 | 网关"哪条消息算已验证" | `gateway` 的 `verifier.messages_status` 查询 | 可信（读 voting-verifier 状态），但信任 router 地址 | `contracts/gateway/src/contract/execute.rs:46-58` |
| B7 | 路由身份 | `config.router` / `config.axelarnet_gateway` 地址 | **可信配置，无运行时校验**：地址错配或合约可升级即失效 | `contracts/gateway/src/contract.rs:76-82`、`contracts/router/src/contract/execute.rs:174-205` |
| B8 | 中继器 | 任何持有 proof 的人 | **完全不可信**：proof 公开即任何人可提交 | `contracts/multisig-prover-api/src/msg.rs`（`ConstructProof` 为 `#[permission(Any)]`） |
| B9 | 目的链执行目标 | 消息里的 `destination_address` | **外部可控**：源链用户任意指定，网关无条件调用 | `contracts/axelarnet-gateway/src/clients/external.rs:27-37` |
| B10 | 合约升级 | `coordinator` / governance / admin | 可信但中心化 | `contracts/coordinator/src/contract/execute.rs` |

### 1.3 每条边界的实质

- **B1/B2 是"读链"边界**：验证者不是自己跑全节点就必然信任 RPC。收据里的 `logs` 是否被伪造，只由 ampd 的 `verify_message(source_gateway_address, tx_receipt, message)` 兜底（`handler.rs:77-90`），它做的是"事件是否由指定网关发出 + 字段是否匹配"，不是"这条链的共识是否真实"。所以 RPC 层是这条路径上唯一没有链上共识保护的环节。
- **B3 是"谁算数"边界**：`take_snapshot` 在 poll 创建瞬间向 `service_registry` 拉取活跃验证者，之后集合变化不影响在途 poll。这既是稳定性设计，也是一个时间窗：对集合的操控在 poll 创建的瞬间生效。
- **B5 是"签名算不算数"边界**：`multisig` 侧不再验证集合来源，任何被授权写入方（admin/governance/authorized prover）都能覆盖集合内容。也就是说 `multisig` 的完整性完全继承写入方的完整性。
- **B6/B7 是"哪条路不验证"边界**：`gateway` 用 `info.sender == config.router` 分流——来自 router 的消息直接进 `route_outgoing_messages`，跳过 `verifier.messages_status` 查询（`contracts/gateway/src/contract/execute.rs:31-44`、`contract.rs:76-78`）。这条捷径的前提是 router 合约永不越权，而 router 的 `route_messages` 又只做"来源网关是否注册 + 方向是否冻结 + ID 格式"三项检查（`router/src/contract/execute.rs:174-205`，入口在 `:208`）。
- **B9 是"执行权"边界**：`axelarnet-gateway::execute` 一旦认下消息就把 `Execute(AxelarExecutableMsg)` 发给消息里指定的 `destination_address`（`external.rs:27-37`），Cosmos 侧没有任何"目标是否可信合约"的白名单。这是跨链消息的固有语义，也意味着目的链上任何暴露 `Execute` 变体的合约都在被动接受外部调用。

---

## 2. 关键状态机与不变量

### 2.1 `gateway`（`contracts/gateway`）

- 状态只有 `CONFIG{verifier, router}`（`src/state.rs:7-14`）和 `OUTGOING_MESSAGES: Map<CrossChainId, Message>`（`src/state.rs:14`）。
- `save_outgoing_message` 同 ID 不同内容 → `MessageMismatch`；同 ID 同内容 → 幂等成功（`src/state.rs:49-67`）。**不变量 I-G1：一个 `CrossChainId` 只能对应一份消息内容。**
- 合约没有 admin、没有 killswitch、没有 config 更新入口（`src/contract.rs` 全文仅 instantiate/execute/query/migrate）。**不变量 I-G2：配置写入只能发生在 instantiate。** 这条同时是安全属性（不可被夺权）和风险（配置错误不可原地修，只能迁移或换合约）。
- `migrations/mod.rs` 只做 `cw2::set_contract_version`，不动存储。

### 2.2 `axelarnet-gateway`（Cosmos 侧）

- 两张表：`ROUTABLE_MESSAGES`（本链发出的消息）与 `EXECUTABLE_MESSAGES: Approved→Executed`（`src/state.rs:9-11, 40-46`）。
- `mark_as_executed` 严格单向：`None → MessageNotApproved`，`Executed → MessageAlreadyExecuted`，`Approved → 校验通过后转 Executed`（`src/state.rs:128-143`）。**不变量 I-A1：一条消息最多执行一次。**
- 执行前校验 `keccak256(payload) == msg.payload_hash`（`src/contract/execute.rs:168-174, 214-224`）。**不变量 I-A2：payload 必须与承诺的哈希一致**——这是"payload 在上链前不公开"机制的落点。
- 三个 `Any` 权限入口：`RouteMessages`、`Execute`、`CallContract`（`src/msg.rs:33-52`）；只有 `RouteMessagesFromNexus` 限定 nexus（`src/msg.rs:55-56`）。

### 2.3 `voting-verifier`

- `WeightedPoll.cast_vote`：非参与者 → `NotParticipant`；已投票 → `AlreadyVoted`；`block_height >= expires_at` → `PollExpired`（`packages/axelar-wasm-std/src/voting.rs`）。
- `finish` 要求 `block_height >= expires_at` 才允许结束（同上）。**不变量 I-V1：poll 不能在到期前被强行结算。**
- 计票用 `saturating_add`，法定人数按快照总权重算（同上）。
- `MAX_MESSAGES_PER_POLL = 1000`（`contracts/voting-verifier/src/contract/execute.rs:27-35`），注释直接写明目的是防止单个超大 poll 把 `Vote` 的 gas 推过 ampd 的 batch 上限造成"某条消息永久卡住"。**这是已修补过的 DoS 面，M2 要验证修补是否只有这一处。**
- `verify_verifier_set` 自身不做签名验证，只发起 poll 并记录 `(message_id, new_verifier_set)`（`execute.rs:59-101`）。**不变量 I-V2：集合轮换的唯一凭据是"当前集合足够权重投票说源链上确实发生了这次轮换"。**

### 2.4 `multisig`

- `StartSigningSession { verifier_set_id, msg, chain_name }`：`Specific(authorized)`（`src/msg.rs:29-35`），`verifier_set_id` 由调用方给，**没有"必须是当前集合"的校验**（`execute.rs:16-73`）。
- `RegisterVerifierSet`：`Elevated, Specific(authorized)`（`src/msg.rs:41-42`），写入即覆盖（`execute.rs:135-145`）。
- 签名有效性：`submit_signature` 用 `info.sender` 定位集合里的 signer，校验签名对 `session.msg` 成立，且 `expires_at >= block_height`（`execute.rs:75-133`、`signing.rs:57-78`）。
- 达成条件：`weight >= verifier_set.threshold`（`signing.rs:41-54`），权重按 `HashMap` 的 key（地址）去重后求和（`signing.rs:80-91`）。**不变量 I-M1：同一地址只贡献一次权重。**
- `session.msg` 是**裸 digest**，`chain_name` / `verifier_set_id` / `session_id` 都不进签名原文（`signing.rs:13-39`）。**不变量 I-M2：域分离完全依赖调用方（prover）在 digest 里绑定**。这是 M2 必须逐 codec 核对的点。

### 2.5 `multisig-prover`

- `ConstructProof` 为 `Any`；内部从 gateway 拉 `outgoing_messages`，并断言"消息数一致"且"目的链 == 本 prover 的 chain_name"（`contracts/multisig-prover/src/contract/execute.rs:26-140`）。
- `PAYLOAD` 以 `payload_id` 为键存储，重复构造时比对内容，不一致 → `PayloadMismatch`。
- digest 由 `query_payload_digest` 产出，入参含 `verifier_set`、`payload`、`FullMessagePayloads`，并用到 instantiate 里的 `domain_separator`（`packages/multisig-prover-api/src/msg.rs`）。
- **不变量 I-P1：proof 只能覆盖目的链为本 prover 所属链、且未与已存 payload 冲突的消息。**

---

## 3. 攻击面枚举

标注含义：**事实** = 我已从源码确认的机制；**假设** = 机制成立但危害取决于未验证前提；**线索** = 值得 M2 优先验证。

### A. gateway 权限与状态更新

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| A-01 | `config.router` 一旦指向恶意/可升级合约，未验证消息可直达 `route_outgoing_messages`，进入 `OUTGOING_MESSAGES` 并被 prover 拉去出 proof | `gateway/src/contract.rs:76-78`、`execute.rs:31-44` | 事实（机制）/ 假设（可达性） |
| A-02 | gateway 无 admin、无 config 更新、无 killswitch：配置错误只能靠迁移修复；反之也意味着没有运行时夺权面 | `gateway/src/contract.rs` 全文 | 事实 |
| A-03 | `route_outgoing_messages` 的重复检查只在单次调用内生效（`check_for_duplicates` 对入参去重），跨调用的防重靠 `save_outgoing_message` 的内容比对；同 ID 同内容重复调用被静默接受 | `execute.rs:60-73`、`state.rs:58-67` | 事实 |
| A-04 | `RouteMessages` 的分流靠 `info.sender` 身份而非消息内容，任何被 router 转发的批次都跳过状态查询 | 同上 | 事实 |
| A-05 | 迁移函数只改版本号，若未来版本加入存储迁移，历史状态布局未做兼容断言 | `gateway/src/contract/migrations/mod.rs` | 线索 |

### B. 验证者共识（voting-verifier）

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| B-01 | 任何人可 `VerifyMessages` / `VerifyVerifierSet`（`Any`），用大批量消息耗尽 poll id、推高状态成本；已有 1000 条上限，但**单块内多次调用仍可累积** | `voting-verifier/src/msg.rs:25-33`、`execute.rs:103-185` | 事实 |
| B-02 | poll 的参与者集合在创建瞬间从 service registry 取快照；若 registry 在创建前被改写（验证者退出/被移除/权重变更），poll 的法定人数基准随之改变 | `execute.rs:345-364` | 事实 |
| B-03 | `Vote` 为 `Any`，权重来自快照；非参与者被 `cast_vote` 拒绝，但"参与者地址"是 Cosmos 地址，谁的地址在快照里谁就能投 | `voting.rs`（cast_vote）、`service_registry` 注册面（M2） | 事实 |
| B-04 | 投票可重复提交？`cast_vote` 有 `AlreadyVoted` 守卫，但 `VOTES` 表在 `vote` 里被覆写（`execute.rs:280-282`），需确认覆写发生在 `cast_vote` 之后是否可导致"改票" | `execute.rs:243-291` | 线索（M2 必查） |
| B-05 | `end_poll` 在 `block_height >= expires_at` 后任意人可调；结算时按地址聚合历史投票，`poll.state(HashMap::from_iter(votes))` 的聚合键是地址字符串 | `execute.rs:293-343` | 线索 |
| B-06 | poll 到期未达阈值后，同一批消息可再次 `VerifyMessages` 开出新 poll；若旧 poll 仍能被 `end_poll` 结算，可能产生两条互相矛盾的状态来源 | `execute.rs:134-148`、`message_status` 查询逻辑 | 线索（M2 重点） |
| B-07 | `PollStarted` 事件携带 `participants` 与 `confirmation_height`，ampd 依赖事件参数决定回看多少块；事件参数与链上快照不一致时可造成验证者视角分叉 | `execute.rs:86-100`、`events.rs` | 假设 |

### C. 密钥轮换（集合更新链条）

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| C-01 | `RegisterVerifierSet` 允许 admin/governance/authorized prover 写入**任意**集合，`multisig` 不校验集合是否来自已验证的轮换 | `multisig/src/msg.rs:41-42`、`execute.rs:135-145` | 事实 |
| C-02 | `StartSigningSession` 接受任意 `verifier_set_id`，包括已被替换的历史集合；旧集合若仍存在存储中即可继续驱动签名会话 | `multisig/src/contract/execute.rs:16-73` | 事实（机制）/ 假设（危害取决于目的链网关当前认定集合） |
| C-03 | `verify_verifier_set` 只发起 poll，不验签；轮换凭据完全等于"当前集合的多数权重说源链发生了轮换" | `voting-verifier/src/contract/execute.rs:59-101` | 事实 |
| C-04 | 轮换期间新旧集合的过渡窗口：目的链网关按自己的"当前集合"验签，prover 按 `CURRENT_VERIFIER_SET` 出 proof；两者不同步时会出现"签名有效但网关拒绝"或"网关接受旧集合签名"的窗口 | `multisig-prover/src/contract/execute.rs`（`CURRENT_VERIFIER_SET`）、`verifier_set_diff_threshold` 语义 | 线索（M2 建模） |
| C-05 | `UpdateVerifierSet` 为 `Elevated`：admin 可在未经 poll 的情况下把 `CURRENT_VERIFIER_SET` 推进到 registry 当前激活集合 | `multisig-prover-api/src/msg.rs`（`UpdateVerifierSet`） | 事实（机制）/ 假设（作恶前提=admin 失陷） |

### D. 重放

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| D-01 | `SigningSession.msg` 不含 `chain_name`/`session_id`/`verifier_set_id`，域绑全在 prover 的 digest 与 chain-codec 编码里；任一 codec 漏绑目的链即可跨链重放同一份签名 | `multisig/src/signing.rs:13-39`、`contracts/chain-codec-*/src/` | 线索（M2 逐 codec 比对） |
| D-02 | `domain_separator` 是 instantiate 参数，同一值被多个 prover 复用即失去区分度 | `multisig-prover-api/src/msg.rs`（`domain_separator` 字段） | 假设（部署面核查） |
| D-03 | 目的链侧防重放（`executeData` 内的 command 批、`cc_id` 唯一性）不在本仓库 wasm 侧实现，属外部 EVM 网关合约；本次范围外但必须作为依赖假设标注 | `contracts/evm-gateway`、`external-gateways/stellar` | 事实（范围外依赖） |
| D-04 | `axelarnet-gateway::call_contract` 用 nexus 的 `tx_hash_and_nonce` 得到 `cc_id`，同一交易内多次调用靠 nonce 区分；nonce 溢出被 `NonceOverflow` 拦下 | `axelarnet-gateway/src/contract/execute.rs:89-114, 294-307` | 事实 |
| D-05 | `CallContract` 为 `Any`：任何人可在本链发起消息，`source_address` 取 `info.sender`。若下游应用把 `source_address` 当身份但未校验链名，可被跨链身份混淆利用 | `axelarnet-gateway/src/contract/execute.rs:100-102` | 假设（应用侧） |

### E. 恶意验证者门槛

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| E-01 | 阈值语义是"权重和 ≥ threshold"，poll 与签名会话都用同一形式；若 threshold 被配置为低值（治理面），少量验证者即可达成 | `signing.rs:41-54`、`voting.rs`（MajorityThreshold） | 事实（机制）/ 部署面核查 |
| E-02 | 单个验证者可对同一 poll 内的 N 条消息一次性投 N 个票（`votes: Vec<Vote>`），权重按"每条消息"独立累计——同一份权重在 poll 内被复用 N 次，这是设计语义而非漏洞，但放大了"单验证者作恶的即刻影响面" | `voting-verifier/src/contract/execute.rs:243-291` | 事实 |
| E-03 | 签名会话里同一地址只算一次权重（`HashMap` 键去重），与 poll 的多票语义相反；两处语义差异需在 M2 确认无混用 | `signing.rs:80-91` | 事实 |
| E-04 | ampd 的 `Vote` 批处理受 `batch_gas_limit` 约束；超大 poll 会导致验证者跳过投票 → 该 poll 必过期 → 消息回到未验证态，形成"定向卡死" | `execute.rs:27-35` 注释所述机制 | 事实（已缓解）/ 线索（缓解是否完备） |
| E-05 | 验证者主机失陷等价于其权重失陷；`CryptoService.Sign` 无二次授权、无速率限制，只有 `KeyId` 校验 | `ampd.proto:197-219` | 事实 |

### F. 中继器与外部 RPC

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| F-01 | RPC 节点可返回伪造/陈旧收据；防线只有"事件是否由指定网关地址发出 + 字段匹配 + 确认深度" | `ampd-handlers/src/bin/evm/gmp/handler.rs:77-90` | 事实 |
| F-02 | `finalization` 未配 flag 时确认深度缺省 `1`（`config.confirmation_height.unwrap_or(1)`），意味着深度 1 即投票 → 源链重组可造成已"验证"的事件消失 | `ampd-handlers/src/bin/evm/main.rs:117-136` | 事实（配置事实）/ 假设（生产配置值未知） |
| F-03 | 中继器完全无需许可：proof 公开后任何人可提交，先到先得；不构成正确性问题，但构成顺序/抢跑面 | `multisig-prover-api/src/msg.rs`（`ConstructProof: Any`） | 事实 |
| F-04 | ampd 与节点的 gRPC 无 mTLS 假设、`Broadcast` 直接把 tx 交给节点；节点可丢弃/重排交易，影响是延迟而非伪造 | `ampd.proto:122-142` | 假设（部署面） |

### G. 升级与治理

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| G-01 | `AuthorizeCallers` 为 `Governance, Proxy(coordinator)`，注释明写"仅在抢救故障 prover 时使用"；一旦被用于常规注册，等于给任意合约签发 `StartSigningSession` 权 | `multisig/src/msg.rs:50-57` | 事实（机制） |
| G-02 | `UnauthorizeCallers` / `DisableSigning` / `UpdateAdmin` 为 `Elevated`：admin 可单方面停摆全部签名 | `multisig/src/msg.rs:59-85` | 事实 |
| G-03 | `coordinator` 一侧的合约部署与地址注册是全部信任关系的装配点（gateway 的 verifier/router 地址、prover 的各依赖地址都在 instantiate 时固定） | `coordinator/src/contract/execute.rs`、各 `InstantiateMsg` | 事实 |
| G-04 | 12 个合约带 `migrations` 模块，迁移鉴权与状态兼容性未统一审计 | `contracts/*/src/contract/migrations/mod.rs` | 线索 |

### H. 依赖与工具链

| ID | 威胁 | 依据 | 状态 |
|---|---|---|---|
| H-01 | 1071 个锁定包；密码学相关 `k256`/`secp256k1`、`ed25519`、`sha3`、`alloy` 任一版本问题直接影响签名校验 | `Cargo.lock` | 线索（M2 跑 `cargo audit`） |
| H-02 | `#[serde(untagged)] ConstructProofMsg`（向后兼容变体）依赖序列化歧义；错误形状的输入可能落入非预期分支 | `multisig-prover-api/src/msg.rs`（`ConstructProofMsg`） | 线索 |
| H-03 | `axm`-style 数学：`saturating_add` 静默饱和，若总权重接近 `Uint128` 上限会掩盖溢出而非报错 | `voting.rs`（`tally`） | 假设（量级上不现实，仅记录） |

---

## 4. 我判断最值得打的三个点

1. **「路由身份即验证」的单点（A-01 / A-04 / B6-B7）**。`gateway` 用 `info.sender == config.router` 一条 if 决定"这批消息要不要查验证状态"。而 `router` 只校验"来源网关已注册 + 方向未冻结 + ID 格式"，不校验消息内容。两个合约的信任链完全靠 instantiate 时的地址正确性，且 gateway 无 admin 无法原地修正。任何能改 router 地址或让 router 被替换的路径（迁移、coordinator 注册、链上治理）都直接等于"未验证消息可以进 proof"。

2. **验证者集合轮换链条（C-01…C-05）**。这是唯一能整体接管协议的路径：`service_registry` 的集合 → prover 的 `UpdateVerifierSet` → `multisig.RegisterVerifierSet`（任意集合、直接覆盖）→ 历史集合仍可驱动签名会话。`verify_verifier_set` 本身不验签，只发起 poll，所以"轮换是否成立"完全等于"当前多数权重说它成立"。再叠加 `verifier_set_diff_threshold` 的过渡窗口，这里既有真实风险也有真实的可用性故障面。

3. **签名域分离的隐性依赖（D-01 / D-02 / C-02）**。`multisig` 签的是裸 digest，`session_id`、`chain_name`、`verifier_set_id` 都不在签名原文里。域绑全部下沉到 prover 的 `domain_separator` 与各 chain-codec 的编码。这是典型的"正确性靠约定"结构：只要有一个 codec 漏绑目的链、或两个 prover 复用了同一个 domain separator、或旧集合仍能发起会话而目的链尚未轮换，同一份签名就能在错误语境下被接受。

补一个不那么显眼但必须进 M2 的：**B-06 / B-04（poll 生命周期与改票）**。`vote` 在 `cast_vote` 之后无条件覆写 `VOTES` 表，`end_poll` 又按 `VOTES` 表重算 `poll.state`。这两个写读的相对顺序，决定了"到期后补票/改票"是否能影响已结算结果。

---

## 5. M2 验证清单

判据一栏写的是"什么算通过"，不通过即升级为 finding。

### 5.1 gateway / router 路由信任

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-01 | `OUTGOING_MESSAGES` 跨调用防重完整性 | 构造同 `cc_id` 不同 payload 的两次 `RouteMessages`（router 身份） | 第二次必须 `MessageMismatch`；同内容第二次必须幂等 |
| TM-02 | `gateway` 无 config 更新入口 | 全量扫描 `ExecuteMsg` 变体与 `CONFIG.save` 调用点 | 除 instantiate 外无写入点 |
| TM-03 | router 身份校验是否只依赖 `config.router` | 读 `gateway::execute` 分流 + 单测模拟非 router 发送 outgoing 批次 | 非 router 必须走 `route_incoming_messages` 并查状态 |
| TM-04 | `router.validate_msgs` 对 `cc_id.source_chain` 的绑定强度 | 构造 source_chain 与发送网关不匹配的批次 | 必须 `WrongSourceChain` |
| TM-05 | 冻结方向语义（`incoming_frozen` / `outgoing_frozen`）双向覆盖 | 冻结后双向各发一批 | 两个方向都必须被拦，不能只拦一边 |
| TM-06 | killswitch 覆盖范围 | `disable_routing` 后调用 `RouteMessages` | 必须 `RoutingDisabled`，且不产生存储写入 |

### 5.2 voting-verifier 共识

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-07 | 改票/补票是否能影响已结算 poll | 到期前投票 → 到期 → `end_poll` → 再 `vote` 同一 poll | 第二次投票必须失败（`PollExpired`），`VOTES` 覆写路径不可达 |
| TM-08 | `VOTES` 覆写与 `cast_vote` 的先后一致性 | 读 `vote` 全流程，构造同一地址两次不同票 | 状态必须以 `AlreadyVoted` 拒绝，或覆写点在守卫之后且不可绕过 |
| TM-09 | poll 重开与状态来源唯一性 | 同一消息两次 `VerifyMessages`（第一次过期） | 旧 poll 结算不能覆盖新 poll 结论；`message_status` 必须只看未过期/最优 poll |
| TM-10 | 快照时刻与法定人数 | 在 poll 创建前后变更 registry 集合 | 在途 poll 的 quorum 不随之后变更漂移 |
| TM-11 | `MAX_MESSAGES_PER_POLL` 边界与多调用累积 | 1000/1001 条边界；同块多次 `VerifyMessages` | 1001 必须拒绝；累积不得突破 gas 预算（用测试计量） |
| TM-12 | 到期边界 `>=` vs `>` | 在 `expires_at-1`、`expires_at`、`expires_at+1` 三处投票/结算 | 三处行为与注释一致，无 off-by-one |
| TM-13 | `verify_verifier_set` 的事件参数与快照一致性 | 对齐 `PollStarted` 的 `participants`/`confirmation_height` 与链上快照 | 完全一致；否则 ampd 视角可分叉 |

### 5.3 multisig 签名与集合

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-14 | `RegisterVerifierSet` 权限边界 | 分别以 authorized prover / admin / governance / 普通地址调用 | 前三者通过、第四者拒绝 |
| TM-15 | 任意集合覆盖的影响范围 | 授权 prover 注册一个全新集合，再 `StartSigningSession` 用其 id | 会话可建立；结合目的链当前集合判断是否可被利用（建模，不只是跑通） |
| TM-16 | 历史集合可复用性 | 轮换后仍用旧 `verifier_set_id` 建会话 | 会话行为明确；若允许，记录过渡窗口风险 |
| TM-17 | 阈值边界 | 权重和 = threshold-1 / threshold / threshold+1 | 恰好等于 threshold 即完成；不足即 Pending |
| TM-18 | 地址去重 | 同地址重复提交签名（构造不同 session 或接口层绕过） | 权重只计一次 |
| TM-19 | 会话过期边界 | `expires_at-1` / `expires_at` / `+1` 提签名 | 与 `validate_session_signature` 的 `<` 语义一致 |
| TM-20 | `msg` 域绑定 | 对每一条 chain-codec 编码路径检查是否绑定 destination chain + domain separator + verifier set | 每条路径都绑定；任一漏绑即 finding |

### 5.4 prover 与 payload

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-21 | `PAYLOAD` 冲突处理 | 同 `payload_id` 不同内容两次 `ConstructProof` | 必须 `PayloadMismatch` |
| TM-22 | 目的链断言 | 构造 `destination_chain != chain_name` 的消息 | 必须拒绝，且不可通过空列表绕过 |
| TM-23 | `expect_full_message_payloads` 双向约束 | 配置 true 传 None、配置 false 传 Some | 两个方向都必须报错（`Missing`/`Unexpected`） |
| TM-24 | `UpdateVerifierSet` 与 registry 的一致性 | 集合差异小于 `verifier_set_diff_threshold` 时调用 | 必须拒绝 |
| TM-25 | `ConfirmVerifierSet` 的状态门 | 未确认时调用 | 必须不改 `CURRENT_VERIFIER_SET` |

### 5.5 axelarnet-gateway 执行面

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-26 | 重复执行 | 同一 `cc_id` 两次 `Execute` | 第二次 `MessageAlreadyExecuted` |
| TM-27 | payload 承诺 | 提交与 `payload_hash` 不符的 payload | `PayloadHashMismatch`，且状态不转 Executed |
| TM-28 | 未批准消息执行 | 对不存在/未批准 `cc_id` 调 `Execute` | `MessageNotApproved` |
| TM-29 | router 特权分支 | 以 router 身份发 `RouteMessages` 到"core 已注册链" | 必须走 Nexus 分支而不是本地 `This` 分支，且不产生越权执行 |
| TM-30 | `RouteMessages` 非 router 分支的消息来源校验 | 非 router 发未记录的 `cc_id` | 必须被 `try_load_routable_msg` 丢弃或 `MessageMismatch` |

### 5.6 ampd 侧读取与投票

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-31 | 事件来源地址绑定 | 伪造同签名事件但 `contract` 不同 | 必须拒绝（`source_gateway_address` 校验不可跳过） |
| TM-32 | 确认深度下限 | 配置 `finalization` 缺省路径 | 明确记录实际取值；深度 1 是否可接受需部署方确认 |
| TM-33 | 收据/日志字段匹配 | 篡改 `event_index`、`tx_hash`、`payload_hash` 各一例 | 全部拒绝，无一落入宽松分支 |
| TM-34 | 投票批处理上限 | 构造接近 `batch_gas_limit` 的 poll | 验证者不会因 gas 跳过投票（或明确记录跳过条件） |

### 5.7 迁移与依赖

| ID | 检查项 | 方法 | 通过判据 |
|---|---|---|---|
| TM-35 | 12 个 `migrate` 入口的鉴权 | 逐合约读 `migrate` 与其 `MigrateMsg` | 全部要求 admin/governance；无一可被任意地址调用 |
| TM-36 | 迁移时状态布局兼容 | 对比 `cw2` 版本与存储键增删 | 无静默丢字段；旧键读取路径有兼容处理 |
| TM-37 | 依赖安全 | `cargo audit`（工具链就绪后） | 无 unmaintained/已知 CVE 落在密码学与序列化包上 |
| TM-38 | `untagged` 序列化歧义 | 构造形状模糊的 `ConstructProof` 输入 | 落到预期变体，不产生"看似 Messages 实为 WithFullPayloads"的解析 |

---

## 6. 本轮未覆盖（明确留给后续）

1. `contracts/evm-gateway`、`external-gateways/stellar`、`chain-codec-solana/stellar/sui` 的编码细节只做了接口级阅读，逐字节绑定关系未核（TM-20 是入口）。
2. `service_registry` 的注册/权重/退出语义完全未展开——它是 B3 的信任根，M2 需要单独一轮。
3. `rewards` 合约只作为事件消费者出现，未审。
4. `coordinator` 的部署装配流程（G-03）只看了消息定义，未追部署参数来源。
5. 目的链侧的防重放（EVM Solidity 网关）不在本仓库，属外部依赖假设。
6. 未做任何编译与动态验证——本机无 Rust 工具链、无 docker（M0 已记录）。

## 7. 需要你决策的两个前置

1. **工具链**：M2 的 TM-01…TM-38 里约 24 条需要跑测试才有说服力。装 rustup（1.98.1 + wasm32）还是维持纯静态推演，需要你点头。
2. **阈值与配置基线**：E-01、F-02、D-02 三条的危害完全取决于生产配置值（voting_threshold、confirmation_height、domain_separator 唯一性）。这些在代码里是部署参数，仓库内查不到。若你能提供部署清单（脱敏后），这三条可以从"假设"升级为"判定"。
