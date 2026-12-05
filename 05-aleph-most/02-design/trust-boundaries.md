# M1 信任边界与数据流 — `05-aleph-most`

- 基线：`9eef7cfd…`（同 M1 其他文件）
- 目的：划清"谁能改变资产状态"，并标出每条边界上被默认信任的输入
- 图中所有地址/密钥/端点均为占位符

---

## 1. 信任分区

| 分区 | 名称 | 受控方 | 决定性程度 |
|---|---|---|---|
| **Z0** | 用户 / 任意外部调用者 | 不可信 | 只可发起请求、不可改变他人资产 |
| **Z1** | 源链合约（EVM `Most`/`MostL2` 或 ink! `most`/`most-l2`） | 链上代码 + owner | **核心信任区**（资产托管在这里） |
| **Z2** | 委员会 / 守护者集合 | 一组 EOA（阈值见 `stride-threat-model.md` §2） | **核心信任区**（唯一能放行跨链请求） |
| **Z3** | 中继器进程（relayer，8 任务） | 运维方 | 半可信（可裁剪/重排/丢弃消息） |
| **Z4** | 签名服务（signer，vsock） | 运维方 | 半可信（持有私钥、无对端认证） |
| **Z5** | Redis 游标 | 运维方 | 半可信（游标可被改写即回放/跳过） |
| **Z6** | RPC / WS 提供方 | 第三方 | 不可信（可伪造 finality、隐瞒事件） |
| **Z7** | 管理密钥（owner EOA） | 运维方 | **最高权限区**（可升级、可提币、可改铸币权） |

---

## 2. 组件与边界总图

```mermaid
graph TB
    subgraph Z0["Z0 不可信外部"]
        U[用户 / 攻击者]
    end

    subgraph Z1a["Z1 源链合约 — EVM L1"]
        MOST[Most<br/>资产锁定 + 请求事件]
        WT[WrappedToken<br/>minterBurner 单地址]
        TL[TransferLimit<br/>仅下限]
        MOST -->|mint/burn| WT
        MOST -.->|try/catch 吞异常| TL
    end

    subgraph Z1b["Z1 目标链合约 — ink! L1"]
        AMOST[most<br/>mint/burn/释放]
        TOK[token PSP22<br/>minter_burner 单地址]
        ORA[Oracle 手动喂价]
        ADV[Advisory 紧急位]
        AMOST -->|mint/burn| TOK
        AMOST -.->|仅链下读取| ADV
        AMOST -->|读价| ORA
    end

    subgraph Z2["Z2 委员会（唯一放行权）"]
        G1[guardian 1]
        G2[guardian 2]
        G3[guardian N]
    end

    subgraph Z3["Z3 中继器进程"]
        L1[EthereumListener]
        L2[AlephZeroListener]
        H1[EthereumEventsHandler]
        H2[AlephZeroEventsHandler]
        CB[CircuitBreaker]
        L1 --> H1
        L2 --> H2
        CB -.->|停机信号| L1
        CB -.-> L2
    end

    subgraph Z4["Z4 签名服务"]
        SG[signer vsock<br/>私钥常驻内存]
    end

    subgraph Z5["Z5 状态"]
        RD[(Redis<br/>两颗块游标)]
    end

    subgraph Z6["Z6 第三方 RPC"]
        RPC1[EVM RPC]
        RPC2[AZERO WS]
    end

    subgraph Z7["Z7 管理密钥"]
        OWN[owner EOA 单签]
    end

    U -->|sendRequest| MOST
    U -->|send_request| AMOST
    MOST -->|CrosschainTransferRequest| L1
    AMOST -->|CrosschainTransferRequest| L2
    L1 --> RPC1
    L2 --> RPC2
    H1 -->|receive_request| AMOST
    H2 -->|receiveRequest| MOST
    H1 -->|SignAzero| SG
    H2 -->|SignEthTx| SG
    G1 & G2 & G3 -->|各自提交一次投票| MOST
    G1 & G2 & G3 -->|各自提交一次投票| AMOST
    L1 <--> RD
    L2 <--> RD
    OWN -->|升级/提币/改铸币权/改委员会| MOST
    OWN -->|set_code/回收/改委员会| AMOST

    classDef core fill:#ffe6e6,stroke:#c00,stroke-width:2px
    classDef semi fill:#fff3cd,stroke:#a80
    classDef untrusted fill:#e8e8e8,stroke:#666,stroke-dasharray: 4 3
    class MOST,AMOST,WT,TOK core
    class Z2 core
    class Z3,Z4,Z5 semi
    class Z0,Z6,Z7 untrusted
```

---

## 3. 两条数据流的时序

### 3.1 EVM → AZERO（`eth → azero`）

```mermaid
sequenceDiagram
    autonumber
    participant U as 用户
    participant M as Most (EVM)
    participant R as relayer/listeners/eth.rs
    participant RD as Redis
    participant H as relayer/handlers/eth.rs
    participant S as signer (vsock)
    participant A as most (ink!)

    U->>M: sendRequest / sendRequestNative
    M->>M: 锁定或销毁资产，requestNonce++
    M-->>R: emit CrosschainTransferRequest
    R->>R: 取 finalized 块，按 sync_step 扫描 [from,to]
    R->>RD: SET ethereum_next_block_number = to+1
    R->>H: mpsc 事件批（容量 1，oneshot ack）
    H->>H: 本地重算 request_hash（LE 16B 拼接）
    H->>A: needs_signature(finalized) 只读预检
    H->>S: SignAzero(payload)
    S-->>H: sr25519 签名
    H->>A: receive_request(hash, committee_id, ...) 交易
    A->>A: only_committee_member + hash 重算 + 记录投票
    A-->>A: signature_count >= threshold → mint / transfer / unwrap
    H->>R: ack（失败则不 ack，整批重试）
```

### 3.2 AZERO → EVM（`azero → eth`）

```mermaid
sequenceDiagram
    autonumber
    participant U as 用户
    participant A as most (ink!)
    participant L as relayer/listeners/azero.rs
    participant H as relayer/handlers/azero.rs
    participant RD as Redis
    participant S as signer (vsock)
    participant M as Most (EVM)

    U->>A: send_request / native_azero
    A->>A: burn / 锁定 / wazero.deposit，request_nonce++
    A-->>L: emit CrosschainTransferRequest（逐块事件）
    L->>L: 窗口 = min(finalized, unprocessed+sync_step-1)
    L->>H: mpsc 事件批（容量 32）
    L->>RD: 内存态推进 + 批 ack 后 SET alephzero_next_block_number
    H->>H: 本地重算 request_hash（abi.encode 32B）
    H->>M: contract_signature_state 只读预检
    H->>S: SignEthTx(chain_id 由请求方指定)
    S-->>H: signed tx
    H->>M: receiveRequest(...)，等待 32 确认
    M->>M: _onlyCommitteeMember + hash 重算 + 累计签名
    M-->>M: 达阈值 → mint / transfer / native 转账
    H->>L: ack(to_block) —— 单事件失败仍 ack
```

---

## 4. 边界清单：被默认信任的输入

| # | 边界 | 被信任的假设 | 若假设失败 | 证据 |
|---|---|---|---|---|
| B1 | U → Z1 | 用户只能影响自己的请求；`requestNonce` 单调且不可预测 | 已由合约保证（`abstract:182/219/245`、`most:370`） | — |
| B2 | Z1 → Z2 | 委员会成员签名即代表跨链事实成立 | 阈值内成员作恶可直接铸造/释放任意数量 | `AbstractMost.sol:333–340`、`most:552–577` |
| B3 | Z2 → Z1 | `_committeeId` 参数的成员集合等于"当前有效委员会" | **旧委员会永久有效**（见 `stride §2` S1） | `AbstractMost.sol:120–142`、`430` |
| B4 | Z6 → Z3 | RPC 给出的 `finalized` 块与事件真实且完整 | 伪造 finality → 错误投票；隐瞒事件 → 请求永不处理 | `listeners/eth.rs:85–123`、`connections/eth.rs:269–300`；`listeners/azero.rs:202–220` |
| B5 | Z3 → Z5 | Redis 仅由本进程写入、单实例 | 游标可被回拨（重放区间）或前推（跳过区间） | `redis/mod.rs:102–157`、`redis-compose.yml:8–9`（无口令） |
| B6 | Z3 → Z4 | vsock 对端是本方 relayer | **任意可达对端可请求任意 payload 的合法签名** | `signer/src/main.rs:97–114`、`122–177` |
| B7 | Z4 → Z3 | 返回的签名对应请求内容 | 仅回显比对，无独立验证 | `signer_client/src/lib.rs:117–133`、`171–192` |
| B8 | Z3 → 链 | 每批事件要么全成功、要么重试 | azero→eth 方向单事件失败仍 ack 并封块 ⇒ 该请求被永久跳过 | `handlers/azero.rs:292–302` |
| B9 | Z3 → 链 | nonce 唯一且严格递增 | 提交前自增 + 跨 await 读改写 ⇒ 可能复用/留空洞 | `contracts_azero_client/src/client.rs:210–243`、`262`、`287–289` |
| B10 | Z1 → Z7 | owner 是可信运营方且密钥安全 | owner 可无时延升级、提走托管资产、改铸币权 | `AbstractMost.sol:115/351–365`、`most:714–719/1213–1239` |
| B11 | Z1 → 外部合约 | `TransferLimit`、`Oracle`、`WETH9`、`StableSwap` 行为符合预期 | 限额因 try/catch 被吞而失效；喂价无变化率限制直接决定费用 | `Most.sol:37–52`、`oracle/lib.rs:84–94` |
| B12 | Z1(L2) → 池 | 池子可兑换且价格合理（99% 下限） | 池子被抽干/失衡时，原生桥接退化为"退回 bazero"或滑点损失 | `MostL2.sol:80–142` |

---

## 5. 链上受控 vs 链下输入

| 数据 | 来源 | 是否链上可验证 | 备注 |
|---|---|---|---|
| `amount`、`destReceiver`、`destToken` | 用户在源链提交 | ✅ 事件即事实 | 目标链不校验 `destToken ∈ supportedPairs` |
| `requestNonce` | 源链合约计数器 | ✅ 进哈希 | 目标链不校验区间/单调性 |
| `committeeId` | 源链合约当前值 | ⚠️ 进哈希，但目标链不校验"是否当前" | EVM：历史 id 永久有效；ink!：整体替换故旧 id 失成员 |
| `requestHash` | 链下重算后提交 | ✅ 目标链本地重算比对 | 两套编码方言，互不通用 |
| 签名集合 | 委员会成员各自上链投票 | ✅ 链上状态 | 无密码学签名，只有地址投票 |
| 事件完整性 | RPC | ❌ 完全依赖 RPC 诚实 | 无轻客户端/证明校验 |
| 块游标 | Redis | ❌ 无 CAS、无 TTL、无认证 | 单点可改写 |
| 停机信号 | Advisory / is_halted / paused | ✅ 链上状态（链下只读） | advisory 故障会使 relayer 拒绝启动 |
| 管理动作 | owner EOA | ✅ 链上执行 | 无 timelock/多签 |

---

## 6. 信任边界的三处结构性弱点（M2 优先）

1. **委员会集合的"追加式"语义（EVM）与"替换式"语义（ink!）不一致**：同一份产品逻辑在两条链上具有不同的撤销语义，跨链信任模型因此不对称。
2. **阈值与成员数在随仓库发布的生产配置中退化为 1**：`hardhat.config.js` 的 sepolia / evm_testnet / evm_mainnet / mainnet 四套配置均为单成员 + `threshold: 1`；`azero/env/{mainnet,testnet,l2_mainnet}.json` 均为单 relayer + `signature_threshold: 1`。Z2 实际退化为单一 EOA。
3. **管理面与业务面共用同一 owner 且无时延**：升级、提币、改铸币权、改委员会、改费率都落在同一密钥上，缺 timelock 与角色分离。
