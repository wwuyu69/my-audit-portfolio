# M1 接口与资产清单 — `05-aleph-most`

- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`（tree `7d06b515…`）
- 方法：静态通读 + 行号级交叉核对（EVM 侧由本人逐行阅读，ink! 侧与 relayer 侧经并行拆解后抽样复核）
- 本文件只做**清单与事实描述**，不含漏洞结论；结论见 `stride-threat-model.md`，验证计划见 `M1-test-matrix.md`
- 所有密钥、地址、端点一律以占位符呈现

---

## 1. 系统构成

| 层 | 组件 | 语言/框架 | 位置 |
|---|---|---|---|
| L1 桥合约（EVM 侧） | `Most`（继承 `AbstractMost`） | Solidity 0.8.20 / Hardhat + UUPS 代理 | `eth/contracts/Most.sol`、`AbstractMost.sol` |
| L2 桥合约（EVM 侧） | `MostL2`（继承 `AbstractMost`） | Solidity 0.8.20 / UUPS | `eth/contracts/MostL2.sol` |
| L1 桥合约（ink! 侧） | `Most` | ink! 4.3.0 | `azero/contracts/most/lib.rs` |
| L2 桥合约（ink! 侧） | `MostL2` | ink! 4.3.0 | `azero/contracts/most-l2/lib.rs` |
| 跨链资产代币 | `WrappedToken`（ERC20 + 单一 minter/burner） | Solidity | `eth/contracts/WrappedToken.sol` |
| 跨链资产代币（ink!） | `Token`（PSP22 + Mintable + Burnable + Ownable2Step） | ink! | `azero/contracts/token/lib.rs` |
| 原生资产封装 | `WETH9`（外部制品）、`bazero`（`WrappedToken` 实例）、`wAZERO`（ink! `WrappedAZERO`） | 混合 | `eth/contracts/`、`azero/external_artifacts/` |
| 流动性池 | `StableSwapTwoPool` + `StableSwapLP` | Solidity（外部制品） | `eth/contracts/StableSwap/` |
| 转账下限 | `TransferLimit`（Chainlink 价格源） | Solidity / UUPS | `eth/contracts/TransferLimit.sol` |
| 费率预言机 | `Oracle`（owner 手动喂价） | ink! | `azero/contracts/gas-price-oracle/` |
| 紧急开关 | `Advisory`（owner 置位） | ink! | `azero/contracts/advisory/lib.rs` |
| 权限基元 | `Ownable2Step` | ink! | `azero/contracts/ownable2step/lib.rs` |
| 链下 | `relayer`（8 个 tokio 任务）、`signer`（vsock 签名服务）、`signer_client`、`contracts_azero_client`、`redis`（游标） | Rust 1.79-nightly（仓库锁定 `nightly-2024-04-28`） | `relayer/` |

审计范围内共 **6 个一手合约**（`AbstractMost`/`Most`/`MostL2`/`WrappedToken`/`TransferLimit` + ink! `most`/`most-l2`/`token`/`advisory`/`oracle`/`ownable2step`），**2 类外部制品**（WETH9、StableSwap），**1 套链下组件**。

---

## 2. EVM 侧入口函数

### 2.1 `AbstractMost`（共享基类，`eth/contracts/AbstractMost.sol`）

| 函数 | 可见性 | 权限 | 状态写入 | 外部调用 | 行号 |
|---|---|---|---|---|---|
| `sendRequest(bytes32,uint256,bytes32)` | external, `whenNotPaused` | 任何人 | `requestNonce++` | `safeTransferFrom` 拉入；非本地代币 `burn` | 150–183 |
| `sendRequestNative(bytes32)` | external payable, `whenNotPaused` | 任何人 | `requestNonce++` | `wETH.deposit{value}` | 191–220 |
| `sendRequestAzeroToNative(uint256,bytes32)` | external, `whenNotPaused` | 任何人 | `requestNonce++` | 拉入 wAZERO + `burn` | 222–246 |
| `receiveRequest(bytes32,uint256,bytes32,uint256,bytes32,uint256)` | external, `whenNotPaused`, `_onlyCommitteeMember(_committeeId)` | 该 `committeeId` 的成员 | `pendingRequests[hash]`、`processedRequests[hash]` | `wETH.withdraw` + 原生转账 / `mint` / `transfer` | 295–341 |
| `pause()` / `unpause()` | external | `onlyOwner` | `_paused` | — | 343–349 |
| `recoverERC20(address,address,uint256)` | external | `onlyOwner` | — | `safeTransfer` 任意代币 | 351–357 |
| `recoverNative(address payable,uint256)` | external | `onlyOwner` | — | 原生转账 | 359–365 |
| `setCommittee(address[],uint256)` | external | `onlyOwner` + `whenPaused` | `committeeId++`、`committee[*]`、`committeeSize`、`signatureThreshold` | — | 367–374 |
| `setWrappedAzeroAddress(address)` | external | `onlyOwner` + `whenPaused` | `wrappedAzeroAddress` | — | 376–380 |
| `addPair(bytes32,bytes32,bool)` | external virtual | `onlyOwner` + `whenPaused` | `supportedPairs`、`isLocalToken` | — | 382–389 |
| `setLocalToken(bytes32,bool)` | external | `onlyOwner` + `whenPaused` | `isLocalToken` | — | 391–396 |
| `removePair(bytes32)` | external | `onlyOwner` + `whenPaused` | `delete supportedPairs[from]`（**不清 `isLocalToken`**） | — | 398–400 |
| `hasSignedRequest` / `needsSignature` / `isInCommittee` | external view | 无 | — | — | 402–431 |
| `receive()` | external payable | `msg.sender == wethAddress` | — | — | 457–459 |

### 2.2 `Most`（L1，`eth/contracts/Most.sol`）

| 函数 | 权限 | 说明 | 行号 |
|---|---|---|---|
| `initialize(committee,threshold,owner,weth)` | `initializer` | 初始化后立即 `_pause()` | 24–35 |
| `setTransferLimitContract(ITransferLimit)` | `onlyOwner`（**不要求 paused**、无事件） | 挂接转账限额合约 | 18–22 |
| `checkTransferAllowed(token,amount)` | internal view override | `try/catch` **吞掉**限额合约任何 revert，失败即放行 | 37–52 |

### 2.3 `MostL2`（L2，`eth/contracts/MostL2.sol`）

| 函数 | 权限 | 状态写入 | 外部调用 | 行号 |
|---|---|---|---|---|
| `initialize(committee,threshold,owner,pool,bazero)` | `initializer` | `stableSwapAddress`、`bAzeroAddress`、`flat_fee=1e18/2` | 结束时 `_pause()` | 43–65 |
| `sendRequestNative(bytes32)` | `whenNotPaused` | **恒 revert**（防止旧签名被误用） | — | 214–220 |
| `sendRequestNative(bytes32,uint256)` | `whenNotPaused` | `requestNonce++` | `handle_flat_fee`(内部转账) → `stablePool.exchange_from_native{value}` → `bazero.burn` | 229–254 |
| `sendTokenRequest(bytes32,uint256,bytes32)` | payable, `whenNotPaused` | `requestNonce++` | `safeTransferFrom` + `burn`；`handle_flat_fee(0)` | 270–306 |
| `sendRequest(bytes32,uint256,bytes32)` | `whenNotPaused` | **恒 revert** | — | 256–262 |
| `onReceiveRequestThresholdMet`（override） | internal | `processedRequests`、`delete pendingRequests` | 原生：`bazero.mint(self)` → `swap_from_bazero` → 原生转账 / 失败退回 bazero；代币：`mint` | 154–183 |
| `setBridgedAzeroAddress` | `onlyOwner` + `whenPaused` | `bAzeroAddress` | — | 308–312 |
| `setFlatFee(uint256)` | `onlyOwner`（**不要求 paused、无上限、无事件**） | `flat_fee` | — | 328–330 |
| `addPair(from,to,bool)`（override） | `onlyOwner` + `whenPaused` | 强制 `isLocal=false` | — | 318–326 |

关键常量：`GAS_LIMIT = 3500`（`AbstractMost.sol:26`）、`BAZERO_TO_NATIVE_RATIO = 1e6`（`MostL2.sol:17`）、`MIN_SWAP_RATE = 99`（`MostL2.sol:23`）。

### 2.4 `WrappedToken` / `TransferLimit`

| 合约 | 函数 | 权限 | 风险面 | 行号 |
|---|---|---|---|---|
| `WrappedToken` | `mint(to,amount)` | `msg.sender == minterBurner` | 单地址即铸币权 | 42–44 |
| `WrappedToken` | `burn(amount)` | `msg.sender == minterBurner` | 从 `msg.sender` 烧 | 46–48 |
| `WrappedToken` | `setMinterBurner(address)` | `onlyOwner`（无事件、无零地址校验） | owner 可重定向铸币权 | 50–52 |
| `TransferLimit` | `setDefaultLimit` / `setUSDOracle` | `onlyOwner` | 无上下界 | 39–58 |
| `TransferLimit` | `minimumTransferAmount` | view | `config.limit / uint256(usdPrice)`（价格 0 或负值未设防） | 62–76 |
| `TransferLimit` | `isRequestAllowed` | view | 只判 `amount >= minimum`，**是下限不是上限** | 81–86 |

---

## 3. ink! 侧入口函数（摘要；完整 48+22 条 message 已核验）

### 3.1 `most`（L1，`azero/contracts/most/lib.rs`）

| 函数 | 权限 | 状态写入 | 外部调用 | 行号 |
|---|---|---|---|---|
| `new(...)` | 构造 | 委员会 id=0、`is_halted=true` | — | 247–320 |
| `send_request` | `ensure_not_halted` | `request_nonce`、`collected_committee_rewards` | PSP22 `burn_from`/`transfer_from`、退费 | 397–426 |
| `send_request_native_ether` | `ensure_not_halted` + weth 已设 | 同上 | `burn_from(weth)` | 432–450 |
| `send_request_native_azero` | `ensure_not_halted` + 金额校验 | 同上，`amount*RATIO` | `wazero.deposit{value}` | 452–490 |
| `receive_request` | `ensure_not_halted` + `only_committee_member(committee_id)` | `signatures`、`pending_requests`、`processed_requests`、`pocket_money_balance` | 原生：`wazero.withdraw`+转账；本地：PSP22 `transfer`；非本地：`mint` | 493–594 |
| `payout_rewards(committee_id,member_id)` | 该 committee 成员（可**代他人**领取） | `paid_out_member_rewards` | 转账到 `payout_accounts` | 656–683 |
| `fund_pocket_money()` | **任何人** | `pocket_money_balance` | — | 686–696 |
| `set_code(code_hash)` | `ensure_owner` | 代码哈希 | `set_code_hash` | 714–719 |
| `set_committee(vec,threshold)` | `ensure_owner` + `ensure_halted` | `committees` **整体替换**、`committee_id+1` | — | 1154–1183 |
| `set_base_fee_constraints(...)` | `ensure_owner`（不要求 halted、无事件、无上下界） | 7 个费率字段 | — | 1014–1036 |
| `set_halted(bool)` | `ensure_owner` | `is_halted` | — | 1188–1207 |
| `add_pair` / `remove_pair` | owner(+halted) | `supported_pairs`、`local_token`（remove 不清 `local_token`） | `minter()` 快照 | 1052–1075 / 1041–1047 |
| `set_weth` / `set_wazero` | owner + halted | `weth` / `wazero` | — | 1080–1097 |
| `set_payout_account` | 委员会成员 | `payout_accounts[caller]` | — | 1104–1120 |
| `set_gas_price_oracle` / `set_eth_transfer_gas_usage` / `set_max_pocket_money` | owner（无事件） | 对应字段 | — | 1126–1148 / 699–711 |
| `recover_psp22` / `recover_azero` | owner（**不要求 halted、无事件**） | — | 转账 | 1213–1239 |

### 3.2 `most-l2`（L2，`azero/contracts/most-l2/lib.rs`）

`send_request`（321–343，仅锁定 `transfer_from`）、`send_request_native_azero`（345–370）、`receive_request`（373–461，达阈值后原生 `unwrap_azero_to` 或 PSP22 `transfer` 释放）、`set_flat_fee`（573–580，owner、不要求 halted、无上限、无事件）、`add_pair`（596–603，**无 minter / 流动性校验**）、`set_code`（463–468）、`recover_psp22` / `recover_azero`（678–705）。

### 3.3 `token` / `advisory` / `oracle`

- `token`：`set_minter_burner`（84–92，owner，无事件/零地址校验）、`mint`（233–240，`ensure_minter`）、`burn`（248–255，`ensure_burner`）；单地址同时是 minter 与 burner（`token/lib.rs:55`）。
- `advisory`：`set_emergency`（51–65，owner）、`is_emergency`（67–70）；**链上 `Most` 不读取该合约**，仅链下 relayer 消费。
- `oracle`：`update_price`（84–94，owner，无变化率/上下界）、`upgrade_contract`（96–104）、`get_price`（107–115）。

---

## 4. 跨链通信接口

### 4.1 请求事件（源链 → 链下）

| 侧 | 事件 | 字段 | 行号 |
|---|---|---|---|
| EVM | `CrosschainTransferRequest(uint256 indexed committeeId, bytes32 indexed destTokenAddress, uint256 amount, bytes32 indexed destReceiverAddress, uint256 requestNonce)` | 5 字段，3 个 topic | `AbstractMost.sol:48–54` |
| ink! | `CrosschainTransferRequest { committee_id, dest_token_address, amount, dest_receiver_address, request_nonce }` | 5 字段 | `most/lib.rs:36–42` |

### 4.2 请求哈希（**两套方言**，两侧各自本地重算）

| 目标链 | 编码方式 | 长度 | 位置 |
|---|---|---|---|
| ink!（EVM→AZERO 方向） | `committee_id(16B LE) ‖ dest_token(32B) ‖ amount(16B LE) ‖ dest_receiver(32B) ‖ nonce(16B LE)` → keccak256 | 112 B | `azero/contracts/shared/src/hash.rs:12–28`；链下复算 `relayer/relayer/src/handlers/eth.rs:82–92` |
| EVM（AZERO→ETH 方向） | `abi.encodePacked(committeeId, destTokenAddress, amount, destReceiverAddress, nonce)` → keccak256（五个字段均为 32B，故 packed 与 aligned 等价） | 160 B | `eth/contracts/AbstractMost.sol:310–318`；链下复算 `relayer/relayer/src/handlers/azero.rs:103–113` |

合约侧均**自行重算并比对**（`AbstractMost.sol:326`、`most/lib.rs:526–536`），因此哈希本身不可伪造；但"签名"语义完全依赖委员会地址集合，不存在密码学签名验证。

### 4.3 确认接口

| 接口 | 语义 | 位置 |
|---|---|---|
| `receiveRequest(...)`（EVM） | 委员会成员各自提交一次；`signatureCount >= signatureThreshold[_committeeId]` 时执行 | `AbstractMost.sol:295–341` |
| `receive_request(...)`（ink!） | 同上；达阈值后按 `local_token` 三分支：原生/本地转账/铸造 | `most/lib.rs:493–594` |
| `needsSignature` / `needs_signature` | 链下轮询用的只读判定（是否还需该地址投票） | `AbstractMost.sol:409–424`、`most/lib.rs:965–988` |
| `request_status` | 链下判定"已签未达阈值 / 已达阈值" | `most/lib.rs:996–1010` |

---

## 5. 核心资产与账本

| 资产 | 托管位置 | 铸造权 | 销毁权 | 释放权 | 对应链上字段 |
|---|---|---|---|---|---|
| EVM 原生/ERC20（WETH、USDT 等本地代币） | `Most` 合约余额 | 无（锁定式） | 无 | `receiveRequest` 达阈值后 `transfer` | `isLocalToken[token]=true`、`supportedPairs` |
| EVM 侧 wrapped 资产（wAZERO、mETH 等） | 用户持有 | `WrappedToken.minterBurner`（= `Most` 地址） | 同一地址 | 铸造型，无释放 | `isLocalToken[token]=false` |
| `bazero`（L2 桥接 AZERO） | 用户 / 池 | `WrappedToken.minterBurner`（脚本设为 `MostL2`） | 同左 | — | `MostL2.bAzeroAddress` |
| AZERO 原生（ink! `send_request_native_azero`） | `Most` 合约余额 + `pocket_money_balance` | 无 | 无 | `receive_request` 原生分支 `withdraw` + 转账 | `Data.pocket_money_balance`、`wazero` |
| ink! PSP22 本地代币 | `Most` 合约余额 | 无 | 无 | `receive_request` 本地分支 `transfer` | `local_token[t]` |
| ink! wrapped 代币（mETH 等） | 用户持有 | `token.minter_burner`（= `Most`） | 同左 | 铸造型 | `local_token` 不存在 |
| 委员会奖励 | `Most`（ink!）合约余额 | — | — | `payout_rewards` | `collected_committee_rewards`、`paid_out_member_rewards` |
| 中继补贴 | `Most`（ink!）合约余额 | 任何人可注入 | — | `send_pocket_money` | `Data.pocket_money_balance` |
| 桥接手续费（EVM L2） | `MostL2` → `owner` | — | — | `handle_flat_fee` | `flat_fee` |
| 流动性池资产 | `StableSwapTwoPool` | `StableSwapLP` minter | — | 用户 swap | `stableSwapAddress` |

**资产不变量（供 M2 使用，此处只登记）**：

1. EVM wrapped 代币总供应 ≤ 对应源链锁定量（跨链守恒）。
2. `Most`（ink!）AZERO 余额 ≥ `pocket_money_balance` + wAZERO 抵押 + 在途负债。
3. 每个 `committee_id` 的 `Σ paid_out_member_rewards ≤ collected_committee_rewards`。
4. `processedRequests[hash] == true` 的请求不可再次改变资产状态。
5. `MostL2` 代币余额 ≥ 未完成请求的应付总额。

---

## 6. 权限根一览（治理面）

| 权限 | EVM 侧 | ink! 侧 |
|---|---|---|
| 升级代码 | `_authorizeUpgrade` → `onlyOwner`（UUPS，**无时延**） | `set_code` → `ensure_owner`（**不要求 halted、无事件**） |
| 冻结全桥 | `pause()` / `unpause()`（owner） | `set_halted(bool)`（owner，部署即 halted） |
| 更换委员会 | `setCommittee`（owner + **必须 paused**） | `set_committee`（owner + **必须 halted**） |
| 铸币权 | `WrappedToken.minterBurner`（owner 可改） | `token.minter_burner`（owner 可改） |
| 提取合约资产 | `recoverERC20` / `recoverNative`（owner，**不要求 paused**） | `recover_psp22` / `recover_azero`（owner，**不要求 halted**） |
| 手续费 | `MostL2.setFlatFee`（owner，不要求 paused） | `set_base_fee_constraints`（owner，不要求 halted） |
| 价格源 | `TransferLimit.setUSDOracle`（owner） | `set_gas_price_oracle`（owner）→ `Oracle.update_price`（owner 手动喂价） |

**不存在 timelock、多签、角色分离（无 AccessControl）**：`AbstractMost` 与 ink! `Most` 均为单 owner 模型，owner 由一个 EOA 承担（部署脚本 `eth/scripts/0_deploy_bridge_contracts.js:65` 传入 `accounts[0]`）。

---

## 7. 链下组件接口

| 组件 | 输入 | 输出 | 状态 | 位置 |
|---|---|---|---|---|
| `EthereumListener` | Eth RPC `finalized` 块 + `Most` 日志 | `mpsc<EthMostEvents>` | 无（游标在 Redis） | `relayer/relayer/src/listeners/eth.rs:49–161` |
| `EthereumEventsHandler` | 事件批 | ink! `receive_request` 交易 | 无（幂等靠链上 `needs_signature`） | `relayer/relayer/src/handlers/eth.rs:219–276` |
| `AlephZeroListener` | AZERO WS 终结块 + 逐块事件 | `mpsc<AzeroMostEvents>` | 无 | `relayer/relayer/src/listeners/azero.rs:68–200` |
| `AlephZeroEventsHandler` | 事件批 | EVM `receiveRequest` 交易（32 确认） | 无 | `relayer/relayer/src/handlers/azero.rs:244–314` |
| `RedisManager` | 块游标广播 | Redis `SET {name}:<key>` | **唯一持久状态** | `relayer/relayer/src/redis/mod.rs:33–157` |
| `signer`（独立进程） | vsock JSON 帧（`SignAzero`/`SignEthTx`/`SignEthHash`） | 签名/signed tx | 私钥常驻内存 | `relayer/signer/src/main.rs:64–177` |
| `AdvisoryListener` / `*HaltedListener` | `is_emergency` / `is_halted` / `paused()` | circuit breaker 事件 | 无 | `listeners/advisory.rs:33–121`、`listeners/azero.rs:239–301`、`listeners/eth.rs:182–235` |

链下**没有任何 request_hash 本地去重集合**，幂等完全依赖链上只读判定 + Redis 游标（详见 `trust-boundaries.md` 第 4 节）。
