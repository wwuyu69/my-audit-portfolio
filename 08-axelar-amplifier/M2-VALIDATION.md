# M2 漏洞验证与测试构造

- 基线：`6215efe581f6a88abe9cb0ef88eb7a995d0f6fa0`（`main`）
- 上一阶段：`publish/M1-THREAT-MODEL.md`（10 条信任边界、8 类攻击面、38 条清单）
- 本阶段产出：TOP 3 验证、配置防御专项、5 条定级问题、3 个测试文件、4 条排除结论

---

## 0. 执行证据等级

先把话说清楚，避免把"读代码得出的判断"和"跑出来的结果"混为一谈。

| 手段 | 状态 | 可复现产物 |
|---|---|---|
| 源码逐行阅读 | 完成 | 本文件所有代码行引用 |
| 算术等价复现（Python，逐行镜像 Rust 语义） | **已执行** | `20-evidence/m2-arithmetic-replica.txt`（3,964 字符） |
| Rust 单元/集成测试 | **已编写、未执行** | `10-tests/*.rs` |
| 合约编译 / Wasm 构建 | **未完成** | — |

Rust 侧未跑通的原因：本机无 C 工具链（`link.exe` / `gcc` / `clang` 均不存在，`vswhere` 缺失），且 rustup 安装在内网吞吐下反复中断——`stable-x86_64-pc-windows-msvc` 只落地了 `cargo.exe`，`rustc.exe` 缺失，`rustup run stable rustc --version` 报 `missing manifest in toolchain`。安装目录隔离在仓库外的 `_audit-env`（`rustup` 187 MB / `cargo` 171 MB / `target` 0 MB），未写入仓库、未改动任何 ignore 规则、未触碰 `.git`。

所以本文件的定级依据是：**代码事实 + 已执行的算术复现**。凡是需要运行期证据才能成立的判断，我都标了「未执行验证」。

---

## 1. TOP 3 攻击面验证结论

| M1 编号 | 结论 | 定级 | 依据类型 |
|---|---|---|---|
| 路由身份即验证（A-01 / A-04 / B7） | 机制成立，但被"配置不可变"封住，降为结构性风险 | 结构性 / 影响 High | 代码事实 |
| 验证者集合轮换（C-01…C-05） | **确认缺陷**：`RegisterVerifierSet` 无来源校验 | High 7.1 | 代码事实 |
| 签名域分离（D-01 / D-02 / C-02） | **确认缺陷**：`domain_separator` 零校验；旧集合复用定级 Medium | Medium 6.1 / 4.1 | 代码事实 + 算术复现 |

### 1.1 路由身份即验证 —— 从"高危"降为"结构性"

危险代码行：

- `contracts/gateway/src/contract.rs:76-78`：`if info.sender == config.router { execute::route_outgoing_messages(...) }`
- `contracts/gateway/src/contract/execute.rs:31-44`：该分支直接写 `OUTGOING_MESSAGES`，**不查** `verifier.messages_status`
- `contracts/router/src/contract/execute.rs:174-205`：router 侧只校验"来源网关已注册 / 方向未冻结 / ID 格式"

触发条件（必须三条同时成立）：

1. 攻击者能让 gateway 的 `config.router` 指向自己控制的地址；
2. 或能让 router 合约以"源链网关"身份行事（即 router 的 `chain_endpoints` 里存在攻击者地址）；
3. 或能让 router 自身的 `route_messages` 接受任意批次。

逐条核对结果：

- 条件 1 不可达。`gateway` 的 `CONFIG` 只有 `instantiate` 一处写入（`contracts/gateway/src/contract.rs:44-57`），全合约无 admin、无 config 更新变体、无 killswitch。`migrate` 是空实现且带 `#[migrate_from_version("1.1")]`（`contracts/gateway/src/contract/migrations/mod.rs`），迁移权限由链级 instantiate 的 admin 字段决定，代码内不提供改写 `CONFIG` 的能力。
- 条件 2 需要 `register_chain` / `upgrade_gateway`（`contracts/router/src/contract/execute.rs:22-51`、`:74-94`），二者在 router 的 `ExecuteMsg` 中受 `Elevated` 权限约束（`contracts/router/src/msg.rs`），需 admin/governance 失陷。
- 条件 3 需要 router 被替换或升级，同样落在治理面。

结论：这不是代码缺陷，是**部署时的信任委托**。它的真实危险在于与"配置不可变"叠加——一旦 instantiate 写错 router 地址，gateway 没有任何运行期手段纠正，只能靠链级迁移，而迁移又需要 admin 被正确设置。因此我把它保留为结构性风险条目（F-M2-06），不套 CVSS 分数，写清前置条件与影响面。

### 1.2 验证者集合轮换 —— 确认缺陷 F-M2-02

危险代码行：

- `contracts/multisig/src/msg.rs:41-42`：`#[permission(Elevated, Specific(authorized))] RegisterVerifierSet { verifier_set }`
- `contracts/multisig/src/contract/execute.rs:135-145`：整个函数体只有一次 `VERIFIER_SETS.save`，**没有任何入参校验**

对照：同 crate 内 `register_pub_key`（`execute.rs:147-170`）要求签名自证地址，`start_signing_session`（`:16-73`）至少校验 killswitch 与集合存在性。唯独 `register_verifier_set` 是裸写入。

触发链（我按攻击者视角串完整的）：

```
1. 攻击者取得一个被授权的 caller（prover 合约被替换 / AuthorizeCallers 误用 / admin 失陷）
2. 攻击者自造 VerifierSet：signers = {自己的地址: 自己的公钥, weight = 巨大}, threshold = 1, created_at = 当前高度
3. RegisterVerifierSet(该集合)        -> 无需任何凭据，直接落库
4. StartSigningSession(该集合id, 任意digest, chain_name)  -> 通过（集合存在即可）
5. 攻击者对 digest 签名 -> SubmitSignature -> weight >= threshold -> 会话 Completed
6. 产出 (signatures, executeData) 交给中继器
7. 目的链网关若当前认定的 signer set == 步骤 2 的集合，则消息被接受执行
```

第 7 步是这条链的成败分界，也是我给它 AC:H 的原因：目的链网关认的是自己存的集合，不会因为 Axelar 侧写入就自动跟随。所以单独利用的后果是"签名会话被污染 + 合法 prover 的集合被覆盖导致真实签名失效（拒绝服务窗口）"，要升级为消息伪造还需配合轮换确认流程被同步污染。

修复方向（不动被测代码，只给建议）：

1. `RegisterVerifierSet` 增加来源绑定：入参必须携带 `poll_id`，函数内部查询 `voting_verifier` 的确认结果，只接受 `SucceededOnSourceChain` 的集合；或
2. 只允许写入 `service_registry` 当前活跃集合的快照（比较成员与权重），任何差异直接拒绝；
3. 拒绝 `created_at` 小于当前存储集合的写入（防回滚到旧集合）；
4. 保留写入事件的完整内容（当前 `Response::default()` 连事件都没有，审计不可见）。

CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:H/A:H` = **7.1 High**
（S:C 的理由：受损组件是 Axelar 上的 multisig，受影响组件是目的链网关，二者属不同安全权威域）

### 1.3 签名域分离 —— 确认缺陷 F-M2-01 + F-M2-03

危险代码行：

- `contracts/multisig/src/signing.rs:13-39`：`SigningSession.msg` 就是裸 `MsgToSign`，`chain_name` / `verifier_set_id` / `session_id` 都只是会话元数据，**不进签名原文**
- `contracts/multisig/src/signing.rs:57-78`：`signature.verify(&session.msg, pub_key)`，只对裸 digest 验签
- `contracts/multisig-prover/src/contract.rs:50`：`domain_separator: msg.domain_separator`，**原样入库，零校验**
- `contracts/multisig/src/contract/execute.rs:16-73`：`start_signing_session` 接受任意 `verifier_set_id`

域绑定的实际情况：签名有效性只证明"某个集合的若干成员签了这 32 字节"。这 32 字节里到底有没有链名、有没有集合版本，完全取决于 `multisig-prover` 的 `query_payload_digest` 与各 chain-codec 的编码实现。也就是说，**跨链重放的防线不在 multisig，而在 prover + codec 这一层约定里**。

`domain_separator` 的防御现状（这是你要求我重点看的"部署参数防御性编程"）：

| 检查项 | 结果 |
|---|---|
| 是否有非零校验 | **无**。全 crate 没有对 `domain_separator != [0u8;32]` 的断言 |
| 是否有唯一性校验 | **无**。没有任何注册表或跨实例比对 |
| 是否有格式校验 | 仅 serde hex 长度校验（32 字节），不校验语义 |
| 测试是否暴露了这一点 | 是。`contracts/multisig-prover/src/contract.rs:185`、`:386`、`:746` 三处测试夹具都写 `domain_separator: [0; 32]` |

也就是说：部署方把 separator 写成全零、或在两条目的链上复用同一个值，合约不会报错，也不会有事件提示。这条我给 Medium 6.1，因为它是"必要非充分"条件——要造成跨链重放，还需要目的链侧存在接受同一 digest 的执行路径（本仓库不含 EVM 网关源码，无法闭环验证）。

`F-M2-03`（旧集合可建会话）单独成立且更弱：`VERIFIER_SETS` 只写不删（`contracts/multisig/src/contract/execute.rs:139-142`），`start_signing_session` 不比较"是否当前集合"。影响是轮换过渡期内旧密钥仍能产出有效签名，以及旧密钥失陷后的持续签名能力。

已执行的反向验证（见 `20-evidence/m2-arithmetic-replica.txt` T6）：`VerifierSet::id()` 覆盖 `threshold` 与 `created_at`（`contracts/multisig/src/verifier_set.rs:49-69`），所以"同成员不同阈值"会得到不同 id，`RegisterVerifierSet` 的覆盖写入**不会**静默降级阈值——这条假设被排除。

---

## 2. 配置防御专项（E-01 / F-02 / D-02）

按你的指示，把这三条当"极可能触发的配置漏洞"审，判据是：有没有硬编码默认值、有没有上下限、有没有一致性校验。

### 2.1 E-01 投票阈值 —— 类型层有强防御，部署面有残余风险

| 检查项 | 结果 | 证据 |
|---|---|---|
| 低阈值（<50%）能否配置 | **不能**。`MajorityThreshold::try_from` 要求 `numerator > denominator/2` | `packages/axelar-wasm-std/src/threshold.rs:126-144` |
| 0 值能否配置 | 不能。`nonempty::Uint64` 在构造期拒绝 0 | `threshold.rs:91-98` |
| 超过 1 的比值 | 不能。`Threshold::try_from` 返回 `OutOfInterval` | `threshold.rs:58-73` |
| 是否有硬编码默认值 | 无默认阈值，必须显式给 | `contracts/voting-verifier-api/src/msg.rs` |
| 修改是否影响在途 poll | 不影响，注释明确"只对未来的 poll 生效" | `contracts/voting-verifier/src/msg.rs:35-51` |
| 是否有"最少验证者数"下限 | **无**。只约束权重比例 | 同上 |

已执行验证（replica T1）：`1/2`、`50/100`、`3/7`、`0/5`、`5/0`、`6/5` 全部被拒；`51/100`、`5000001/10000000`、`1/1`、`2/3` 通过。

残余风险定性：**部署面**。阈值只要"略微过半"（如 51/100），一个持有 >50% 权重的实体即可独立通过任何消息与任何集合轮换。代码不阻止，也没有"至少 N 个独立验证者"的约束。这不是代码缺陷，但它把安全性完全押在权重分布的均衡上，属于必须在部署清单里固定并审计的参数。

顺带记录一个隐式耦合（replica T4）：`Tallies::consensus` 用 `find_map` 取第一个达标项，`tallies` 是 `HashMap`，迭代顺序不稳定。当前之所以安全，是因为"quorum > 总权重的一半"保证了不可能有两项同时达标。这个前提由阈值类型维持，但 consensus 里没有显式断言。若未来有人放宽阈值类型或引入"多选"语义，这里会静默退化。

### 2.2 F-02 确认深度 —— 有一处有效防御，有一处无下限

| 检查项 | 结果 | 证据 |
|---|---|---|
| `ConfirmationHeight` 模式缺值 | **硬报错** `MissingConfirmationHeight`（有效防御） | `ampd-handlers/src/bin/evm/main.rs:117-121`、`error.rs:10-11` |
| `RPCFinalizedBlock` 模式缺值 | `unwrap_or(1)`，注释自承认该值在此模式不使用（死默认） | `main.rs:122` |
| 值本身是否有下限 | **无**。`Option<u64>` 直接接受 `Some(0)` | `main.rs:38` |
| 是否与链的最终性策略做一致性校验 | 无 | `main.rs` 全量 |
| 是否有硬编码的最小安全深度 | 无 | 同上 |

可触发的具体形态：在 `ConfirmationHeight` 模式下把 `confirmation_height` 写成 `0` 或 `1`。此时 ampd 在事件所在块尚未获得足够确认时就投票。源链发生重组（reorg）时：被投票的 `ContractCall` 可能从链上消失或内容变更，而投票结论已经写进 poll → 目的链执行一条源链上并不存在的消息（完整性受损）；反过来，合法消息也可能因事件消失被永久判 `FailedOnChain`（活性受损，且 `verify_messages` 对 `FailedOnSourceChain` 不再重投，`contracts/voting-verifier/src/contract/execute.rs:136-144`）。

CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:H/A:N` = **5.3 Medium**

修复：解析期 `ensure!(h >= 1)`；按链名维护最小深度硬下限（EVM 主网类 12+，L2 视桥设计）；缺省不允许静默兜底。

### 2.3 D-02 域分隔符 —— 零防御

已在 1.3 详述。补充一条一致性缺口：`InstantiateMsg` 的文档要求"hex 无 0x 前缀"（`packages/multisig-prover-api/src/msg.rs` 字段注释），但类型是 `Hash` + `serde(with = "axelar_wasm_std::hex")`，校验止步于"能否解出 32 字节"。既没有"非全零"，也没有"跨实例唯一"，更没有写入事件供事后核查。

CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:L/I:H/A:N` = **6.1 Medium**

---

## 3. 问题档案

### F-M2-01｜prover 的 domain_separator 无任何语义校验

- 位置：`contracts/multisig-prover/src/contract.rs:50`
- CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:L/I:H/A:N` = **6.1 Medium**
- 触发条件：部署方在两条目的链上复用同一 separator，或写入全零；无需攻击者权限即可发生
- 影响：域分离失效，为跨链/跨协议签名复用提供必要条件；单独不可完成伪造
- 修复：instantiate 断言非零；coordinator 维护已用 separator 注册表；事件中输出 separator 供审计

### F-M2-02｜RegisterVerifierSet 接受任意集合，无来源校验

- 位置：`contracts/multisig/src/contract/execute.rs:135-145`（权限在 `msg.rs:41-42`）
- CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:H/A:H` = **7.1 High**
- 触发条件：authorized caller 失陷 / `AuthorizeCallers` 误用 / admin 或 governance 失陷
- 影响：注入攻击者集合 → 签名会话污染 → 真实 prover 签名失效（DoS 窗口）；若与轮换确认同步被污染，则升级为消息伪造
- 修复：见 1.2 四条

### F-M2-03｜StartSigningSession 不校验集合是否为当前集合

- 位置：`contracts/multisig/src/contract/execute.rs:16-73`；集合存储只写不删（`:139-142`）
- CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:L/A:L` = **4.1 Medium**
- 触发条件：任一 authorized caller 传入历史 `verifier_set_id`
- 影响：轮换后旧密钥仍可驱动会话；过渡期"旧集合签名"可被尚未轮换的网关接受
- 修复：维护 current 指针；会话记录集合世代；对非当前集合的会话打标记并在事件中标注

### F-M2-04｜确认深度无下限，`Some(0)` 合法

- 位置：`ampd-handlers/src/bin/evm/main.rs:117-136`、`:38`
- CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:H/A:N` = **5.3 Medium**
- 触发条件：`ConfirmationHeight` 模式配置 0 或 1
- 影响：源链重组后执行不存在的消息，或永久误判失败
- 修复：`ensure!(h >= 1)` + 按链硬下限 + 缺失拒绝启动

### F-M2-05｜poll 与签名会话的过期比较符不一致

- 位置：`packages/axelar-wasm-std/src/voting.rs`（`if block_height >= self.expires_at` → `PollExpired`）vs `contracts/multisig/src/signing.rs:64-68`（`if session.expires_at < block_height` → 关闭）
- CVSS 3.1：`AV:N/AC:H/PR:H/UI:N/S:C/C:N/I:L/A:N` = **2.8 Low**
- 已执行验证（replica T5）：高度 100、`expires_at=100` 时，poll 拒绝投票、session 接受签名
- 影响：审计口径不一致；极端时序下签名参与晚于投票截止，难对齐"谁在窗口内签了名"
- 修复：统一为 `>=` 拒绝，或显式文档化差异并写入事件

### F-M2-06｜路由身份即验证（结构性，不打 CVSS）

- 位置：`contracts/gateway/src/contract.rs:76-78`、`contracts/gateway/src/contract/execute.rs:31-44`、`contracts/router/src/contract/execute.rs:174-205`
- 影响面：一旦 router 地址错配/被替换，未验证消息可直达 proof 产出，且 gateway 无 admin 无法原地修正
- 处理建议：部署清单里对 `gateway.config.router`、`router.chain_endpoints[*].gateway` 做交叉校验与链上断言；把二者的地址一致性做成部署后自检脚本

---

## 4. 被排除的假设（附证据）

| M1 编号 | 原假设 | 结论 | 证据 |
|---|---|---|---|
| B-04 / B-06 | 改票或补票可污染已结算结果 | **排除** | `cast_vote` 有 `NotParticipant` / `PollExpired` / `InvalidVoteSize` / `AlreadyVoted` 四道守卫；`finish` 二次调用报 `PollNotInProgress`。replica T3 全部复现 |
| E-01 | 低阈值可通过配置写入 | **排除**（类型层） | `MajorityThreshold` 强制 >50%，replica T1 |
| TM-01 | 同 `cc_id` 不同内容可覆盖 outgoing 消息 | **排除** | `contracts/gateway/src/state.rs:58-67` 的 `MessageMismatch` 分支；测试 `tm-gateway-and-axelarnet.rs` 覆盖 |
| TM-27 | payload 校验失败会消耗消息（导致合法 payload 无法执行） | **排除**（按代码路径） | `mark_as_executed` 的 `validate` 在 `save(Executed)` 之前执行，失败即 `?` 返回，状态仍为 `Approved`（`contracts/axelarnet-gateway/src/state.rs:128-143`） |

---

## 5. 测试用例

三个文件，共 10 个用例，覆盖清单里 8 条（TM-01 / TM-07 / TM-08 / TM-11 / TM-12 / TM-17 / TM-26 / TM-27 / TM-28）。

| 文件 | 放置位置 | 用例数 | 覆盖 |
|---|---|---|---|
| `10-tests/tm-gateway-and-axelarnet.rs` | `contracts/gateway/tests/` + `contracts/axelarnet-gateway/tests/`（两段，文件内有分段说明） | 5 | TM-01 ×2、TM-26、TM-27、TM-28 |
| `10-tests/tm-threshold-and-quorum.rs` | `packages/axelar-wasm-std/tests/` | 3 | TM-17 ×2、TM-12 |
| `10-tests/tm-poll-lifecycle.rs` | `packages/axelar-wasm-std/tests/` | 7 | TM-07 ×3、TM-08、TM-11、TM-12 ×2 |

运行方式（工具链就绪后）：

```
cargo test -p gateway            tm01
cargo test -p axelarnet-gateway  tm26
cargo test -p axelar-wasm-std    tm0
```

状态：**未编译、未执行**。两处需要按 crate 版本微调：`PollId::from(1u64)` 的构造方式、`nonempty::Vec::try_from` 的调用形式。文件里已用注释标出。

已执行且通过的等价验证：`10-tests/arithmetic-replica.py` → `20-evidence/m2-arithmetic-replica.txt`，逐行镜像 `Threshold` / `Snapshot::quorum`（mul_ceil）/ `cast_vote` / `finish` / `consensus` / `signers_weight` / `VerifierSet::id` 的语义，6 组共 40 余个断言点。

---

## 6. 未覆盖与限制

1. 没有编译与运行证据。所有结论可被源码复核，但缺"执行证明"。工具链补齐后 `10-tests/` 可直接落位运行。
2. 目的链侧（EVM 网关合约）不在本仓库，F-M2-01 的最终影响无法闭环——需要目的链代码才能判定"同一 digest 能否在另一条链被执行"。
3. `service_registry` 的注册/权重/退出语义仍未展开，而 F-M2-02 的写入方正是它授权的 prover。这是下一轮最该补的一块。
4. `chain-codec-*` 四条编码路径的逐字节域绑定未核（TM-20 只做了结构与 id 层面的验证）。
5. TM-14（权限矩阵）没有写成测试：`ExecuteMsg` 变体依赖 `VerifierSet` 等复杂构造，静态比对已足够给出结论，动态测试收益低。
6. `Some(0)` 确认深度是按类型推断的可达性，没找到实际部署样例；这一点依赖你后续提供的脱敏配置。

---

## 7. 脱敏与隔离自证

- 全部引用使用仓库相对路径（`contracts/...:行号`），无本机绝对路径、无用户目录前缀、无盘符。
- 无真实私钥、无 RPC 地址、无 IP、无 token；测试夹具一律用 `Addr::unchecked("verifier-a")` 之类占位。
- 工具链隔离在仓库外的 `_audit-env`（不在 git 树内，`target/` 为空），未新增 ignore 规则、未改动 `.git`、未执行任何 Git 写命令。
- `publish/` 与 `10-tests/` 为本阶段唯一产出目录；`00-m0/`、`12-logs/` 未改动（仅 `20-evidence/` 新增复现输出一份）。
