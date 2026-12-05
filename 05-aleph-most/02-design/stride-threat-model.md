# M1 STRIDE 威胁模型 — `05-aleph-most`

- 基线：`9eef7cfd…`
- 输入：`interface-asset-inventory.md`（接口/资产）、`trust-boundaries.md`（边界 B1–B12）、M0 敏感性观察项
- 说明：本文件给的是**攻击面与可验证假设**，不是已证实漏洞；每条都配 M2 的验证路径。定级为"若假设被证伪则造成的后果"，与利用难度分开标注。

---

## 0. STRIDE 汇总

| ID | 攻击面 | STRIDE | 定级 | 证伪难度 | M2 验证形态 |
|---|---|---|---|---|---|
| S1 | 委员会轮换不撤销（EVM 追加式存储） | Elevation of Privilege / Tampering | **Critical** | 低（确定性） | `_poc_` 合约测试 |
| S2 | 生产配置阈值退化为 1（单守护者/单中继器） | Spoofing / Repudiation | **Critical** | 低（配置事实） | `_holds_` 配置断言 + 单密钥端到端 |
| S3 | 入站请求缺少域约束（token/committeeId/nonce） | Tampering | High | 中 | `_poc_` + `_holds_` |
| S4 | signer 无对端认证、`chain_id` 由请求方指定 | Spoofing / EoP | High | 中 | `_poc_` 本地 vsock 复现 |
| S5 | 消息丢失与重复（ack 语义 / nonce gap / 游标无原子性） | Denial of Service / Repudiation | High | 中 | `_holds_` 状态机不变量 + 故障注入 |
| S6 | 管理权单点无时延（升级/提币/改铸币权/改费率） | EoP / Tampering | High | 低（代码事实） | `_poc_` 权限矩阵 |
| S7 | 限额与价格面失效（下限语义、异常吞没、无变化率限制） | Tampering | Medium-High | 低 | `_poc_` + `_holds_` |
| S8 | 原生资产路径语义不一致与供给守恒缺口 | Tampering / DoS | Medium-High | 中高 | `_holds_` 守恒不变量 |
| S9 | 敏感面暴露（dev 私钥落日志、明文私钥脚本、Redis 无口令） | Information Disclosure | Medium | 低 | `_holds_` 配置/日志断言 |

---

## 1. S1 — 委员会轮换不撤销：旧委员会永久保有放行权（EVM）

**STRIDE**：Elevation of Privilege / Tampering　**定级**：Critical

**事实链**

1. `_setCommittee` 只做**写入**：`committee[keccak256(committeeId, member)] = true`，从不删除旧条目（`eth/contracts/AbstractMost.sol:128–138`）。
2. `setCommittee` 仅把 `committeeId` 自增后再次调用 `_setCommittee`（`AbstractMost.sol:367–374`）。
3. `receiveRequest` 的权限判定是 `_onlyCommitteeMember(_committeeId)`（`AbstractMost.sol:302`），只检查"该地址是否属于**参数给定的那个** committeeId"（`430`），**从不与当前 `committeeId` 比较**。
4. 阈值取 `signatureThreshold[_committeeId]`（`333`），旧 id 的阈值同样永久保留（`141`）。
5. 请求哈希包含 `committeeId`（`310–318`），而 `requestNonce` 由调用方传入（`301`）——旧委员会可自行挑选任意未用过的 nonce 构造全新请求。

**后果**：委员会轮换（通常因成员退出或密钥泄露而触发）**不能撤销**被移除成员的能力。任何一名历史成员（或其密钥持有者）可独立构造 `committeeId = 旧id` 的请求并自我满足阈值（旧阈值为 1 时尤其直接），触发 `onReceiveRequestThresholdMet` 的铸造/释放分支（`248–288`），无限增发 wrapped 资产或提取锁定资产。

**对照**：ink! 侧 `set_committee` 执行 `self.committees = committee_set`（`azero/contracts/most/lib.rs:1169–1174`），整体替换映射，旧 id 的成员资格 **被真正清除**。同产品两条链的撤销语义不一致，说明 EVM 侧更可能是实现遗漏而非设计选择。

**M2 验证**：`_poc_` 部署 `Most`（committee A = 1 人，threshold 1）→ `pause` → `setCommittee(B)` → `unpause` → 由 A 直接调用 `receiveRequest` 完成一笔"新"请求 → 断言 `WrappedToken.balanceOf(attacker) > 0` 且 `processedRequests[hash] == true`。
**修复方向（M4 预研）**：`receiveRequest` 增加 `if (_committeeId != committeeId) revert`，或在 `_setCommittee` 时清空旧条目。

---

## 2. S2 — 生产配置把委员会退化为单一密钥

**STRIDE**：Spoofing / Repudiation　**定级**：Critical（信任模型层面）

**事实链**

| 配置 | 守护者数量 | 阈值 | 位置 |
|---|---|---|---|
| Hardhat `sepolia` | 1 | `1` | `eth/hardhat.config.js:112–122` |
| Hardhat `evm_testnet` | 1 | `1` | `eth/hardhat.config.js:141–150` |
| Hardhat `evm_mainnet` | 1 | `1` | `eth/hardhat.config.js:168–177` |
| Hardhat `mainnet`（以太坊） | 1 | `1` | `eth/hardhat.config.js:195–200` |
| `azero/env/mainnet.json` | 1 | `1` | `azero/env/mainnet.json:3–7` |
| `azero/env/testnet.json` | 1 | `1` | `azero/env/testnet.json:3–7` |
| `azero/env/l2_mainnet.json` | 1 | `1` | `azero/env/l2_mainnet.json:3–7` |
| `azero/env/dev.json`（仅本地） | 3 | `2` | `azero/env/dev.json:3–9` |

只有本地 dev 配置使用了 3/2 的多签语义；所有对外网络配置均为 **1/1**。

**后果**：`Z2` 分区的"阈值"在设计上提供了容错，但在配置上不存在。单把 EOA 私钥即可铸造任意 wrapped 资产、释放全部锁定资产；同时该密钥一旦泄露，`Repudiation`（无法区分合法跨链与伪造跨链）也随之成立。合约层的多签能力形同虚设。

**加剧因素**：同一把密钥的泄露路径在链下被放大——`signer` 服务无对端认证（S4）、dev 模式把私钥写进日志（S9）、`relayer/scripts/run_signer.sh:3–8` 明文持有私钥表。

**M2 验证**：`_holds_` 配置断言（解析四套 env 与 hardhat config，断言"生产网络必须 `committee.len() >= 3 && threshold >= 2`"），并以 `_poc_` 在本地 devnet 用单密钥完成双向桥接与任意增发，量化"单点即全桥"。
**说明**：这是**部署配置**问题，不是合约缺陷；报告中应单列为"信任模型与配置基线"，避免与代码漏洞混计。

---

## 3. S3 — 入站请求缺少域约束

**STRIDE**：Tampering　**定级**：High

**事实链**（EVM 与 ink! 同构）

1. `receiveRequest` 不校验 `destTokenAddress` 是否在 `supportedPairs` 中。EVM 侧用 `isLocalToken[_destTokenAddress]` 二选一（`AbstractMost.sol:274–285`），ink! 侧用 `local_token` 三分支（`most/lib.rs:558–577`）。
2. 不校验 `_committeeId` 为当前值（S1）。
3. 不校验 `_requestNonce` 的区间、单调性或"未被源链发出"这一事实——入站 nonce 只被动参与哈希。
4. `removePair` 只删 `supportedPairs`，**不清 `isLocalToken`**（`AbstractMost.sol:398–400`；ink! `1041–1047` 同样只删 `supported_pairs`），于是"已下线交易对"的代币仍保留 mint/转账语义。

**后果**：在阈值被满足的前提下，可对任意代币地址执行 mint 分支（若该地址的 `minterBurner` 是桥合约，则直接铸出该代币；若指向别的合约，则调用其 `mint` 接口）。与 S1 组合时，历史委员会可对"从未上线"的资产发起铸造。`removePair` 遗留的 `isLocalToken` 会让"已下架"资产继续走释放/铸造路径。

**M2 验证**：
- `_poc_`：以合法委员会身份提交 `destToken = 未入 pairs 的 WrappedToken`，断言 mint 成功（证明域约束缺失）。
- `_holds_`：断言不变量"任何被打上 `processedRequests` 的请求，其 `destToken ∈ supportedPairs` 的当时值"。

---

## 4. S4 — 签名服务的信任边界

**STRIDE**：Spoofing / Elevation of Privilege　**定级**：High

**事实链**

1. `signer` 绑定 `VsockAddr::new(VMADDR_CID_ANY, port)` 并直接 `accept`，无对端校验、无连接数限制（`relayer/signer/src/main.rs:73–74`、`97–114`）。
2. 收到命令即签名，不校验 payload 内容、不校验目标合约/委员会/金额（`main.rs:122–177`）。
3. `SignEthTx` 的 `chain_id` 由**请求方**写入（`main.rs:164–174`；客户端 `signer_client/src/lib.rs:163–167`）。
4. 客户端侧仅把地址/链 id 回显比对，无独立验签（`signer_client/src/lib.rs:117–133`、`171–192`）。
5. 私钥来源为 CLI 参数 / 环境变量（`signer/src/main.rs:17–24`、`signer_docker/entrypoint.sh:7–10`），无常驻 KMS。
6. dev 派生路径会把 32 字节私钥 hex 写入 `info!` 日志（`relayer/relayer/src/main.rs:169–180`）。

**后果**：任何能连上 vsock 端口的进程都可获得"以守护者身份签名"的能力；`chain_id` 由请求方决定意味着同一笔交易可被重放到另一条链（若签名链上存在同 nonce 的账户状态）。这与 S2 叠加后，构成"单一密钥 + 无认证签名口"的完整攻击链。

**M2 验证**：`_poc_` 在本机起 `signer`，用独立客户端连接并发起 `SignEthTx(chain_id=B)`，断言返回可被 B 链接受的签名；`_holds_` 断言"signer 只应响应白名单 CID/公钥"。

---

## 5. S5 — 消息丢失与重复

**STRIDE**：Denial of Service / Repudiation　**定级**：High

**事实链**

1. **azero→eth 单事件失败仍封块**：批内每个事件 spawn，失败仅 `warn` + 触发 circuit breaker，随后仍 `ack.send(to_block)`（`relayer/relayer/src/handlers/azero.rs:278–302`），listener 收到 ack 即写 `seal+1`（`listeners/azero.rs:163–167`、`redis/mod.rs:114–124`）⇒ 该请求**永久跳过**，无补偿队列。
2. **eth→azero 反向语义相反**：任一事件失败则不 ack，整批重试（`handlers/eth.rs:255–260`），靠链上 `needs_signature` 去重。
3. **Azero nonce 提交前自增**（`contracts_azero_client/src/client.rs:262`、`287–289`），失败留空洞；`load` 与 `fetch_add` 跨 `await`（`210–226`、`228–243`）可能复用同一 nonce。
4. **Redis 游标无 TTL、无 CAS、无认证**（`redis/mod.rs:149–157`；`scripts/redis-compose.yml:8–9` 无 `requirepass`），`{name}:` 前缀可被任意改写。
5. **双轨游标**：azero 侧内存态先推进（`listeners/azero.rs:160–161`），持久化在批 ack 后（`163–167`），崩溃重启后区间被重复处理。
6. 事件解码失败仅 `trace` 后丢弃（`contracts_azero_client/src/client.rs:179–188`），合法请求可被静默跳过。

**后果**：可被利用/触发的 DoS：某笔合法跨链请求在目标链永不落地（资金停留在源链合约）；或区间被重复处理导致重复投票（在阈值 1 时直接重复放行）。二者都不需要攻击者持有密钥，只需要能影响一次 RPC 响应或一次 Redis 写入。

**M2 验证**：`_holds_` 状态机不变量（"每个源链事件最终要么 `processed`、要么出现在 `pending` 或被显式记入失败表"），配故障注入（模拟单事件 revert、模拟 Redis 写失败、模拟进程重启）。

---

## 6. S6 — 管理权单点且无时延

**STRIDE**：Elevation of Privilege / Tampering　**定级**：High

| 动作 | 约束 | 事件 | 位置 |
|---|---|---|---|
| EVM 升级 `_authorizeUpgrade` | `onlyOwner`，**不要求 paused** | 无 | `AbstractMost.sol:115` |
| ink! `set_code` | `ensure_owner`，**不要求 halted** | 无 | `most/lib.rs:714–719` |
| EVM `recoverERC20` / `recoverNative` | `onlyOwner` | 无 | `AbstractMost.sol:351–365` |
| ink! `recover_psp22` / `recover_azero` | `ensure_owner`，**不要求 halted** | 无 | `most/lib.rs:1213–1239` |
| `WrappedToken.setMinterBurner` | `onlyOwner` | 无 | `WrappedToken.sol:50–52` |
| `MostL2.setFlatFee` | `onlyOwner`，无上下界 | 无 | `MostL2.sol:328–330` |
| ink! `set_base_fee_constraints` | `ensure_owner`，无上下界 | 无 | `most/lib.rs:1014–1036` |
| `Most.setTransferLimitContract` | `onlyOwner`，**不要求 paused** | 无 | `Most.sol:18–22` |

**后果**：owner 单钥可在无停机、无公告、无链上事件的情况下：替换全部逻辑、提走托管资产（含用户锁定代币与 pocket money）、把铸币权重定向到攻击者地址、改费率。审计无法从链上事件重建治理历史，因为多数管理函数不发事件。`renounceOwnership` 被显式禁用（`AbstractMost.sol:118`），意味着 owner 永久存在。

**M2 验证**：`_poc_` 权限矩阵测试（逐函数断言"非 owner 调用 revert / owner 调用成功且无事件"），产出"治理动作影响面"表。

---

## 7. S7 — 限额与价格面失效

**STRIDE**：Tampering　**定级**：Medium-High

1. `TransferLimit` 语义是**最小额**而非最大额：`isRequestAllowed = _amount >= minimumTransferAmount(_token)`（`TransferLimit.sol:81–86`）⇒ 不存在任何单笔/累计上限，`LimitExceeded` 只在"金额过小"时抛出。
2. `Most.checkTransferAllowed` 用 `try/catch` 吞掉限额合约的任何 revert（`Most.sol:37–52`），注释明示"behave as if the transferLimit is not set"⇒ 价格源故障即限额完全失效（fail-open）。
3. `minimumTransferAmount` 的 `config.limit / uint256(usdPrice)`（`TransferLimit.sol:69–72`）对 `usdPrice <= 0` 未设防（负数转 `uint256` 会变成极大值；`0` 会除零 revert，但被 try/catch 吞掉后同样 fail-open）。
4. ink! 侧费率：`get_base_fee` 乘算未用 `checked_mul`（`most/lib.rs:648`），而 `overflow-checks = false`（`azero/contracts/most/Cargo.toml:40`）；`Oracle.update_price` 无变化率与上下界（`gas-price-oracle/contract/lib.rs:84–94`），owner 可一次性把价格推到极端。

**后果**：不存在"大额转移拦截"能力；价格源或限额合约异常时保护自动关闭；费用计算在极端参数下可能回绕（`u128` 溢出）。对用户表现为费用异常或请求无法成交，对协议表现为缺少风控闸门。

**M2 验证**：`_poc_` 用极小额 + 极大额各发一笔（证明下限语义）；模拟限额合约 revert（证明 fail-open）；`_holds_` 断言 `get_base_fee ∈ [min·relay, max·relay·(1+buffer)]`。

---

## 8. S8 — 原生资产路径与供给守恒

**STRIDE**：Tampering / Denial of Service　**定级**：Medium-High

1. `MostL2.native_transfer`：先 `bazero.mint(self)`，再 `swap_from_bazero`，**swap 失败时把 bazero 直接转给收款人**并只发 `SwapFailed` 事件（`MostL2.sol:120–129`）。收款人期待的是原生币，实际收到的是 12 位小数的 bazero，语义与金额单位都不一致。
2. `calc_min_amount_out_swap` 先除后乘：`(amount/100)*99`（`MostL2.sol:69–78`）⇒ `amount < 100` 时下限为 0，滑点保护失效；且 `amount` 与 1e6 比率混用，单位换算依赖调用方精度。
3. EVM 原生转账用 `GAS_LIMIT = 3500`（`AbstractMost.sol:26`、`267–273`），失败仅发事件不 revert，资金滞留合约，需要治理动作取回（注释已承认）。
4. ink! 侧 `recover_azero` 不区分 `pocket_money_balance` 与 wAZERO 抵押（`most/lib.rs:1229–1239`），owner 可提走补贴余额；`send_pocket_money` 读-改-写无原子保护（`596–624`）。
5. `WrappedToken.minterBurner` 单地址（`WrappedToken.sol:13`、`28–40`），`token.set_minter_burner` 同样单地址（`token/lib.rs:55`、`84–92`）⇒ 供给守恒完全依赖"该地址只被桥逻辑调用"。

**后果**：原生桥接在池子异常时产生"错误资产、错误精度"的支付；小额转账不受滑点保护；提币路径可触及本应专款专用的补贴/抵押余额；一旦 minter 地址被治理改错，供给可无限膨胀且无链上上限。

**M2 验证**：`_holds_` 守恒断言（AZERO 余额 ≥ pocket money + wAZERO 抵押 + 在途负债；wrapped 供应 ≤ 源链锁定量），`_poc_` 小额 swap（`amount < 100`）证明零滑点下限。

---

## 9. S9 — 敏感面暴露

**STRIDE**：Information Disclosure　**定级**：Medium

| 项 | 事实 | 位置 |
|---|---|---|
| dev 私钥进日志 | 32 字节私钥 hex 拼入 `info!` | `relayer/relayer/src/main.rs:169–180` |
| 硬编码助记词 | dev 账户派生用常量助记词 | `relayer/relayer/src/main.rs:54` |
| 硬编码测试私钥 | 单测用 `ETH_PRIVATE_KEY` 常量 | `relayer/signer/src/main.rs:191–193` |
| 明文私钥脚本 | 3 把 eth 私钥硬编码在数组 | `relayer/scripts/run_signer.sh:3–8` |
| 明文 dev 种子 | `deployer_seed` 明文配置 | `azero/env/dev.json:8`、`bridgenet.json:8` |
| Redis 无口令 | `redis://127.0.0.1:6379`，compose 端口直通 | `redis/config.rs:103–104`、`scripts/redis-compose.yml:8–9` |
| Hardhat dev 助记词 | `DEV_MNEMONIC` 常量 | `eth/hardhat.config.js:9–10` |

**后果**：这些值本身是 devnet 固定值，但**一旦被误用于生产构建或镜像**（`signer_docker/entrypoint.sh` 从环境变量注入），即成为直接失密点；日志路径还意味着任何日志采集端都能拿到私钥。

**M2 验证**：`_holds_` 配置/日志断言（"生产构建不得包含 dev 助记词常量；`info!` 级日志不得包含 32 字节 hex"）。

---

## 10. 攻击面之间的组合关系

```mermaid
graph LR
    S2["S2 单密钥阈值"] -->|持有唯一密钥| S1["S1 旧委员会永久有效"]
    S2 -->|唯一密钥| S3["S3 入站无域约束"]
    S4["S4 signer 无认证"] -->|取得签名| S2
    S9["S9 私钥泄露面"] -->|取得密钥| S2
    S1 -->|构造任意请求| MINT["无上限铸造 / 释放"]
    S3 -->|任意代币地址| MINT
    S6["S6 管理权单点"] -->|升级或提币| DRAIN["直接提走托管资产"]
    S5["S5 消息丢失"] --> STUCK["合法请求永久卡住"]
    S7["S7 限额失效"] -->|无上限闸门| MINT
```

结论：S1/S3 是"代码层可验证的授权缺口"，S2/S4/S9 是"信任模型与密钥面塌缩"，S6 是"治理面单点"。三类叠加后，桥的安全性实际上由**单一 EOA 的保密性**决定，而非由多签阈值决定。

---

## 11. 与 M0 敏感性观察项的对应

| M0 观察项 | 归入 | 处理方式 |
|---|---|---|
| `relayer/scripts/run_signer.sh` 硬编码 3 把私钥 | S9 | `_holds_` 配置断言；报告中 `<REDACTED>` |
| `relayer/signer/src/main.rs` 硬编码 `ETH_PRIVATE_KEY` | S4 / S9 | 同上 |
| `azero/env/{dev,bridgenet}.json` 明文 `deployer_seed` | S9 | 同上 |
| `external_artifacts` 入库制品来源 | S8 | M2 记录制品哈希与来源 |
| `eth/hardhat.config.js` `DEV_MNEMONIC` | S9 | 同上 |
