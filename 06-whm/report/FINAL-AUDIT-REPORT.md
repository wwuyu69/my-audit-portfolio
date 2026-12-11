# galacticcouncil/whm 跨链消息与资产流转审计

**对象**：`galacticcouncil/whm` — Wormhole 之上的跨链消息与资产走廊集合（EVM / NEAR / Solana / Hydration）
**基线**：`6952a3034d2a5d647b9406917e5669bb3eb9a180`（`master`，tree `778de42c…`，642 个提交，1049 个跟踪文件）
**时间**：2026-12
**性质**：静态审计 + 离线双轨验证；未接触任何链上状态

---

## 0. 结论

我在这个仓库里找到两个 P1：一个是 Basejump 走廊的快路付款在目标链上没有任何结算证明，另一个是 landing 池的支付授权既不分资产也不分走廊。前者我打了补丁并用双轨用例验证了前后差异；后者需要改配置与授权模型，属于建议级，不在本次补丁范围。

另有五个 P2 与三个 P3。最值得项目方注意的不是单个缺陷，而是一个模式：**同一条走廊家族里，安全断言只落在了部分成员身上**——Intents 两条路径都做了"结算已释放"检查，Basejump 没做；PSM 两个合约都防住了 emitter 映射的缺省 0，消息基类没防。发现缺陷的位置，往往是"别人都做了、这里漏了"的地方。

| # | 发现 | 定级 | 定性 | 补丁 |
| --- | --- | --- | --- | --- |
| F-01 | Basejump 快路付款与结算释放解耦 | **P1** | 已证实 | 是（`0002`） |
| F-02 | Landing 支付授权不分资产、不分走廊 | **P1** | 已证实 | 否（建议） |
| F-03 | 未绑定链等价于授权零 emitter | P2 | 已证实（机制）/ 未验证（可达性） | 是（`0001`） |
| F-04 | 历史 bridge 授权未在迁移中撤销 | P2 | 未验证 | 否（运维） |
| F-05 | 源价格时间戳在目的链被丢弃 | P2 | 已证实 | 否（建议） |
| F-06 | 治理 fast-track 与同一 Safe 跨两链 | P2 | 已证实（代码/配置）/ 未验证（签名人） | 否（设计） |
| F-07 | 快路消息丢失后用户无认领入口 | P2 | 已证实 | 否（建议） |
| F-08 | 关键授权变更不发事件 | P3 | 已证实 | 否（建议） |
| F-09 | 仓库内私钥卫生（含一处来源未明） | P3 | 已证实 / 未验证（来源） | 否（清理） |
| F-10 | ZecUtxoEmitter 不绑定地址与账户 | P3 | 已证实 | 否（链下） |
| — | IntentEmitter 取整边界 | 已排除 | 已排除 | — |
| — | 治理批量升级检测 | 已排除 | 已排除 | — |

没有 P0：我没有找到无需特权、单笔交易即可拿走托管资产或凭空铸出负债的路径。

---

## 1. 范围与基线

| 项 | 值 |
| --- | --- |
| 仓库 | `https://github.com/galacticcouncil/whm.git` |
| 提交 | `6952a3034d2a5d647b9406917e5669bb3eb9a180` |
| Tree | `778de42ca4d847ac00944b89b05ad907a4e530b2` |
| 分支 | `master` == `origin/master` |
| 文件 | 1049 跟踪（1019 × `100644`，30 × `100755`） |
| 锁文件 | `pnpm-lock.yaml` `63f078d0…`、`contracts/foundry.lock` `79106f04…`、`contracts/soldeer.lock` `786d3fd2…`、`crates/near/Cargo.lock` `849230a4…`、`crates/solana/Cargo.lock` `574b6cca…` |

在范围内：`contracts/src/**`（53 个 `.sol`）、`crates/near/contracts/{ntt-manager,utxo-withdraw,intent-router}`、`crates/solana/programs/oracle-emitter`、`agents/relayer`（作为信任边界）、`migrations/**`（部署配置与授权顺序）、`contracts/scripts/**`。

不在范围内：`agents/scan` 与 `agents/broadcaster` 的业务正确性、`chopsticks/**` 探针自身正确性、前端静态资源、Wormhole/OpenZeppelin/Aave/NEAR 运行时本身的实现漏洞。

三条走廊的结构差异是本报告的主线：

- **Basejump**（EVM → Hydration）：同一笔交易里先 NTT 结算、再发快路消息；目标链 `BasejumpLanding` 从预注资池付款。
- **Intents v1 / v2**（Hydration → Ethereum）：NTT 结算 + 指令 VAA（v1）或转账载荷（v2）配对，付款前显式断言结算已释放。
- **PSM**（Base USDC ↔ HOLLAR）：双向都有"入站排队 + 可取消"的兜底，emitter 一次性冻结。

---

## 2. 方法与局限

方法：先冻结基线并登记污染源（含仓库自带的 12 个代理指令文件，一律不执行），再读入口表与资产账本，按信任边界（Z0–Z7）建威胁模型，最后对两条最可证明的攻击面写双轨用例、打补丁、跑四个状态。

局限，写在前面：

1. **没有链上状态**。凡涉及"生产部署的实际阈值/实际 owner"，只能以 `deployments/prod/*.json` 为准，而那是"写入即审计记录"，仓库内无法自证。这类结论我一律标未验证。
2. **自带套件不是基线证明**。它在原始态就有 2 条 fork 用例因缺 RPC 失败；在补丁态另有 12 条失败，逐条定性见 §5。
3. **依赖是解析子集**。`contracts/dependencies/` 里 OpenZeppelin 只有编译所需的文件（contracts 35 个、upgradeable 3 个），不是完整包树；本机 `git clone` 大仓库必断，改用按钉死 sha 逐文件拉取，脚本随报告发布。
4. **12 条攻击面里只落地了 2 行的双轨用例**（F-01、F-03）。其余 10 行的判据写进了 M1 的矩阵，装置（mock core、mock NTT、代理夹具）已经具备，可以续做。

---

## 3. 逐条发现

### F-01 · Basejump 快路付款与结算释放解耦（P1，已证实，已补丁）

**位置**：`contracts/src/basejump/BasejumpReceiver.sol:29-39`；对照 `contracts/src/intents/IntentReceiver.sol:180-193`。

**攻击路径**：源链 `BasejumpEmitter.bridgeViaWormhole` 在同一笔交易里先 NTT 结算（`BasejumpEmitter.sol:95-99`）再发快路消息（`:138-139`），这部分是真的。但目标链的 `_processMessage` 解出 `TransferPayload` 后直接调 `landing.transfer`，三件事没做：不把 `transferSequence` 与任何结算对应、不读 NTT manager 的 `isMessageExecuted` / `getInboundQueuedTransfer`、不设金额上限。

NTT 自己的接口注释写明了顺序问题：`isMessageExecuted` 在入站限流之前置真（`contracts/src/ntt/interfaces/INttManager.sol:44-47`），所以"已投递"不等于"已释放"。结算卡在 Hydration 的入站队列期间，快路付款照付，池子出现缺口，后续用户进入 `pendingTransfers` 队列。

**双轨对比**（`test/_poc_/T01_settlement_unbound_payout.t.sol`、`test/_holds_/T01_settlement_attested_payout.t.sol`）：

| 用例 | 基线 | 补丁态 |
| --- | --- | --- |
| 无结算即付款（全部使用同一份部署，无 NTT manager） | PASS | FAIL `SettlementNotAttested(30,7)` |
| 未 attest 时付款必须被拒 | FAIL | PASS |
| 一份结算只能撑一笔付款 | FAIL | PASS |
| `isMessageExecuted == false` 时 attest 被拒 | FAIL | PASS |
| 入站排队时 attest 被拒 | FAIL | PASS |

基线 POC 同时断言了：`completeTransfer` 不 revert、`0x…0401` 的 dispatch 记录器被调用一次、`pendingTail() == 0`（走立即支付分支）、反解码出的调用体为 `pallet 79 / call 0` + 消息里的收款人与金额（42 字节，SCALE compact u128 四字节模式）。

**修复**：`attestSettlement(bytes)` 无许可地读结算 VAA，校验 `transfer.to == landing`，用 `keccak256(emitterChainId, message)` 向 NTT manager 求证 `isMessageExecuted` 且未排队，通过后把金额记入 `settlementCredit[chain][sequence]` 并标记 digest 已计入；`_processMessage` 从该台账扣减后付款。存储只追加在 `landing` 之后，wire format 不变，源链无需同步升级。

`payoutDecimals` 为 0 时按"裁剪单位即付款单位"处理：≤8 位精度精确，>8 位精度信用偏小导致**拒绝而非超付**。

**残余风险**：活性依赖一次额外的 attest 调用（无许可，但没有它不付款）；信用以 `(源链, sequence)` 为键而非 digest，因为 `TransferPayload` 里没有 emitter 字段；不覆盖"结算到了、快路消息不来"（见 F-07）。

### F-02 · Landing 支付授权不分资产、不分走廊（P1，已证实，未补丁）

**位置**：`contracts/src/basejump/BasejumpLanding.sol:29, 58-60, 80-95`。

`authorizedBridges` 是一张 `address => bool`。拿到它的地址可以调 `transfer(任意 sourceAsset, 任意 amount, 任意 recipient, "")`，`sourceAsset` 只用来查 `destAssetFor`，不校验这条资产是否来自该 bridge 所服务的走廊。仓库自己承认这一点：`migrations/definitions/basejump-ethereum/index.ts:31-33` 写着"the landing does not scope a bridge to an asset … this receiver gains authority over the whole pool, EURC included"。

**影响**：任何被授权的 bridge（当前每个走廊一个 receiver，加上历史遗留的 MDA）都能动用池子里**所有**资产。权限的粒度是"整池"，不是"这条走廊的这个资产"。

**建议**（P1，需产品决策）：把授权改成 `(bridge, sourceAsset) => bool`，或让 `transfer` 只接受该 bridge 注册过的资产；同时给 `setAuthorizedBridge` 加事件。代价是每个新走廊多一次授权调用，换来的是"一个被攻陷的 receiver 只能动它那条走廊的余额"。

**关联**：F-04 是这条授权模型下最具体的敞口。

### F-03 · 未绑定链等价于授权零 emitter（P2，机制已证实，已补丁）

**位置**：`contracts/src/MessageReceiver.sol:12, 50-51, 63-65`。

`authorizedEmitters` 是 `mapping(uint16 => bytes32)`，未写过的键读 0；判权用 `!=` 相等比较，于是"这条链没绑定"与"这条链授权了 `0x00…00`"是同一件事。任何 `emitterChainId` 指向未绑定链、`emitterAddress` 为 0 的 VAA 都能落到 `_processMessage`。

仓库自己在两个 PSM 合约里针对同一缺省打了补丁并写明原因（`HollarBaseFacilitator.sol:139-143`、`HollarBaseVault.sol:257-261`）。`BasejumpReceiver` 与 `OracleReceiver` 没有——这正是"别人都做了、这里漏了"的第二个例子。

**加重情节**：跨链预言机的 receiver 在迁移末尾被 `setOwner(0)` 放弃所有权（`migrations/definitions/oracle-relay-ethereum/011-renounce@receiver.ts:12-16`），同一次 renounce 让 `setAuthorizedEmitter` 与 `_authorizeUpgrade` 永久失效。任何在 renounce 前未被绑定的链，其缺省状态**不可修复**，只能重新部署。

**双轨对比**：同一个 `{chainId: 999, emitter: 0x00…00}` 输入，基线打到 `BasejumpReceiver` 与 `OracleReceiver` 都会被接受（前者还触发了池子支付），补丁态都以 `NotAuthorizedEmitter` 拒绝；而两个 PSM 合约在两种状态下都拒绝。

**可达性未验证**：Wormhole 的 `emitterAddress` 是发布合约地址，不可能为 0。所以这是纵深防御缺口，不是可利用路径。我把它定在 P2 而不是 P1，就是这个原因。

**修复**：基类加一行 `if (sourceAddress == bytes32(0)) revert NotAuthorizedEmitter();`。零存储改动、零接口改动，一处覆盖全部继承者。

### F-04 · 历史 bridge 授权未在迁移中撤销（P2，未验证）

**位置**：`migrations/envs/prod/basejump-base.env:44-52`；`migrations/actions/basejump-landing/setAuthorizedBridge.ts:18-27`。

env 文件写得很直白：MRL 时代的 `XcmTransactor` MDA 是"在 landing 上持有授权的那个地址"，要在 go-live 的同一批 TC 调用里 `setAuthorizedBridge(this, false)`；另一个被取代的直连源"still armed (landingDest + EURC manager set) and deployer-owned"。

`git grep setAuthorizedBridge -- migrations/definitions` 没有任何结果：撤权不是迁移步骤，是一次人工 TC 调用。所以在仓库层面我能证明的只有"存在一条要求人工撤权的路径"，不能证明"已经撤了"。

**为什么是 P2 而不是 P3**：如果没撤，F-02 的敞口就从"将来某个被攻陷的 receiver"变成"一个已经退役、不再有结算来源的组件"，后者没有任何理由继续持有全池支付权。

**验证命令**：`cast call <LANDING> "authorizedBridges(address)(bool)" <LEGACY_MDA>`。我没有 RPC，所以标未验证。

### F-05 · 源价格时间戳在目的链被丢弃（P2，已证实）

**位置**：`contracts/src/oracles/OracleReceiver.sol:51-55`；`OracleEmitter.sol:59`；`crates/solana/programs/oracle-emitter/src/instructions/send.rs:115-120`；`oracle.rs:35-51`。

`_handleOracleUpdate` 用 `vm.timestamp`（VAA 信封时间）做单调性与新鲜度判断，载荷里的第四个字段（源价格时间戳）在解码时就被丢弃（`:51` 的 `(, bytes32 assetId, uint256 price,)`）。而 EVM 侧的 `OracleEmitter` 往那个字段里填的是自己的 `block.timestamp`（`:59`），Solana 侧的 `send_price` 填的是 Scope 的 `unix_timestamp`（`send.rs:119`）——一个填错、一个填对，但两者到了目的链都被丢掉。

净效果：目的链能判断"这条 VAA 有多旧"，不能判断"这个价格有多旧"。EVM 路径的源侧陈旧检查在适配器里（`AggregatorV3Adapter.sol:33`，`maxAge = 0` 时关闭），Solana 路径**没有任何陈旧检查**（`oracle.rs` 读完时间戳就再也没用过）。

**建议**：`OracleReceiver` 把载荷里的时间戳读出来参与判断（与 `vm.timestamp` 取较小者做新鲜度上限），并在 Solana 侧对 `last_updated_slot` 或 `unix_timestamp` 设一个上限。

### F-06 · 治理 fast-track 与同一 Safe 跨两链（P2，已证实/未验证）

**位置**：`contracts/src/governance/GovernanceExecutor.sol:278-282`；`migrations/envs/prod/governance-{ethereum,base}.env:12-14`；`psm-base.env:41,44,57`。

`execute` 对任何人是开放的，唯一与调用者相关的是 fast-track 分支：`msg.sender == $.vetoer` 且 `block.timestamp < record.executableAt` 时，一条已排队的治理动作可以**立即**执行，跳过 24h 否决窗。这是设计（技术委员会的应急通道），但它意味着否决窗只约束别人。

配置层面更值得记：同一个 `0xD557…81E7` 同时是 Ethereum 与 Base 的 TC Safe、Base vault 的 `GUARDIAN`/`TREASURER`/`NEW_OWNER`。迁移会链上核对该 Safe 的 `getThreshold()`/`getOwners()` 与 env 一致（`migrations/actions/governance/deploy.ts:355-367`），所以"4-of-7"这个数字是可信的；但两个链上实例的签名人是否同一组人，只能读链上 `getOwners()`——我没有 RPC，标未验证。

另外，部署的时序参数压在代码下限上：`VETO_PERIOD_SECONDS=86400` 恰等于 `MIN_VETO_PERIOD`，`EXECUTION_GRACE_PERIOD_SECONDS=604800` 恰等于 `MIN_EXECUTION_GRACE_PERIOD`（`GovernanceExecutor.sol:19-21`）。零余量。

### F-07 · 快路消息丢失后用户无认领入口（P2，已证实）

**位置**：`contracts/src/basejump/BasejumpLanding.sol:80-95, 159-162`。

快路 VAA 已签名但永远不被投递时，源链的结算已经完成、gross 已进池子，收款人拿不到 net。landing 没有"凭 VAA 认领"的路径：支付只能由 `authorizedBridges` 发起，或由 owner `withdraw` 提走。也就是说用户的钱在池子里，**赎回权在 owner 手上**。

对照 Intents：VAA 本身就是提款凭证，任何人任何时候都能提交（`IntentReceiver.sol:82`），没有这一层依赖。仓库自己也记了这个待办：`migrations/definitions/basejump-ethereum/index.ts:45-48` 的 "Nothing relays the fast path"。

### F-08 · 关键授权变更不发事件（P3，已证实）

`BasejumpLanding.setAuthorizedBridge`（`:149-151`）、`MessageReceiver.setAuthorizedEmitter`（`:84-86`）、`setOwner`（`:80-82`）、`OracleReceiver.setOracle`（`:70-72`）都不发事件；而同一语义在 `IntentReceiver.setEmitter`（`:212-215`）那边有 `EmitterUpdated`。结果是监控方无法只靠日志发现"池子的支付授权换了人"或"某条链的入站 emitter 被改"，只能靠事后读 storage 对比快照。

这不是漏洞，但它让 F-02/F-04 这类敞口的检测手段退化，所以单独列出。

### F-09 · 仓库内私钥卫生（P3，来源一项未验证）

31 个跟踪文件含 anvil 默认私钥字面量（`sh/` 17、`chopsticks/probes/` 8、`agents/relayer/scripts/` 6），全部位于 `if [ "$ENV" = "fork" ]` 守卫之内（逐个核对过守卫位置，`sh/migrate-utxo-emitter-zec.sh:35-40` 是最典型的形态）。

另有一处无法解释来源的值：`chopsticks/probes/_probeIntentEmitter.ts:102`，前 35 个十六进制字符与 anvil #0 完全相同、其余 29 个不同。我在 `chopsticks/`、`sh/`、`contracts/scripts/` 全量搜 `mnemonic`/`suri`/`seed` 没有任何种子，所以可以排除"由仓库内某个种子派生"，但无法归因。处置：全部掩码，不带原值进任何文档。

### F-10 · ZecUtxoEmitter 不绑定地址与账户（P3，已证实）

`ZecUtxoEmitter.send`（`:66-84`）接受 `zcashAddress` 与 `nearAccount` 两个独立入参：用 `nearAccount` 派生 NTT 收款账户（`:81`），把 `zcashAddress` 原样写进事件（`:83`），不校验二者关系。若链下中继信任事件里的 `zcashAddress` 而不自行从账户反推地址，ZEC 会锁在一个无法提现的账户上。绑定责任在 `agents/utxo`，那部分我没有逐行读，所以只记录了"合约侧无绑定"，没有断言中继实现有缺陷。

### 已排除

- **IntentEmitter 取整边界**：`minEthOut` 向下取整到 8 位（`:83`）后与同样取整的 `bridgeAmount` 比较（`:98,101`），同精度下比较；`assetIn == WETH` 跳过 swap（`:125`）时用余额差记账。逐项读下来没有可让用户少收或多收的路径。保留为回归锚点。
- **治理批量升级检测**：`_isUpgradeCall` 只认 `upgradeToAndCall` 且要求"唯一、0 值"（`:293-297, 414-422`），OZ 5 的 `UUPSUpgradeable` 只暴露这一个入口，`_authorizeUpgrade` 又要求 `msg.sender == address(this)`（`:410`），同一次批量里没有换选择器的余地。

---

## 4. 整体建议

### P0

无。

### P1

1. **合并补丁 `0002`**（F-01）。它把"目标链按消息付款"改成"目标链按已释放的结算付款"，与 Intents 的既有做法对齐。
2. **给 landing 的授权加资产维度**（F-02）。当前粒度是整池，一次授权泄漏等于整池可动。这条需要改 `IBasejumpLanding` 接口和 `addRoute.ts` 的 calldata 生成，所以我没有把它放进本次补丁。

### P2

3. **合并补丁 `0001`**（F-03）：基类拒绝零 emitter。
4. **确认历史 MDA 已撤权**（F-04），并把撤权写成迁移步骤而不是注释。
5. **让价格新鲜度可跨链传递**（F-05）：目的链读载荷里的时间戳，Solana 侧加陈旧上限。
6. **收窄 fast-track 的适用面，或记录它的补偿措施**（F-06）：至少确认两链 Safe 的签名人集合是否同一组；把 `VETO_PERIOD` 与 `GRACE` 从下限抬起一点。
7. **给 landing 加"凭 VAA 认领"的出口**（F-07），让快路消息丢失不再等于资金停在池子里等 owner。

### P3

8. 给所有安全相关 setter 加事件（F-08），至少 `setAuthorizedBridge` 与 `setAuthorizedEmitter`。
9. 清理仓库内的 dev 私钥字面量，或把它们移进 env 模板；那处来源未明的值应当作已泄露处理并轮换相关账户（F-09）。
10. 在链下中继里从 `nearAccount` 反推 `zcashAddress`，而不是信任事件里的字段（F-10）。

---

## 5. 覆盖率与验证结果

### 双轨（本次新增 13 条）

| 状态 | 通过 | 失败 | 失败集合 |
| --- | ---: | ---: | --- |
| 基线（`contracts/src` 原样） | 9 | 4 | T01 的 4 条 HOLDS（`attestSettlement` 不存在） |
| 补丁态（`src_fixed/src`） | 9 | 4 | 4 条 POC（`SettlementNotAttested` / `NotAuthorizedEmitter`） |

两套失败的集合完全对调。

### 仓库自带套件（616 条）

| 状态 | 通过 | 失败 | 跳过 |
| --- | ---: | ---: | ---: |
| 基线 | 600 | 2 | 14 |
| 补丁态 | 588 | 14 | 14 |

新增 12 条失败，逐条定性：

- **8 条「用例把缺陷写成期望」**（`contracts/test/basejump/`）：`testCrossChainTransferHappyPath` 等 8 条用例的形态是"部署 receiver、绑 emitter 与 landing、喂一条快路 VAA、断言 landing 付了钱"。它们把"没有结算也能付"当成了前提。补丁改变了这个前置条件，所以它们在补丁态**必然**失败——这不是回归，是缺陷被写进了测试期望里。
- **4 条「拒绝的层次变了」**（PSM 的 `test_receive{Mint,Redeem}_refuses*`）：断言 `EmitterNotSet` / `UnexpectedEmitterChain`，补丁后在基类早一帧触发 `NotAuthorizedEmitter`。**两个状态都拒绝**，变的只是错误身份。
- **2 条环境性**：`vm.createSelectFork: invalid rpc url`（`mainnet`、`robinhood`），两态相同，与补丁无关。

我没有修改 `contracts/test/**`。这 8 条用例的状态本身就是一项发现：**一个把缺陷写成期望的测试套件，会让后续所有针对该缺陷的修复都显示为"回归"**。

### 未验证项

| 项 | 原因 |
| --- | --- |
| F-04 的链上授权状态 | 无 RPC；命令已给出 |
| F-06 的两链 Safe 签名人是否重叠 | 无 RPC；`getOwners()` 未执行 |
| F-03 的可达性（emitter=0 的 VAA 能否构造） | 取决于 Wormhole 核心，不在本仓库 |
| F-09 那处私钥的来源 | 仓库内无种子可推导，无法归因 |
| 剩余 10 条攻击面（S-03/05/06/07/08/10/11/12 等）的双轨用例 | 本轮只落地 2 行；判据已写进 M1 矩阵，装置已具备 |
| Hydration 侧入站限流是否会在生产中命中 | 参数不在仓库内记录 |

---

## 6. 复现

```bash
# 基线
git clone https://github.com/galacticcouncil/whm.git && cd whm
git rev-parse HEAD   # 6952a3034d2a5d647b9406917e5669bb3eb9a180
```

依赖：正常路径是 `cd contracts && forge soldeer install`（四个依赖的 rev 见 `contracts/soldeer.lock`）。如果 soldeer 在本机装不完——我在自己的机器上遇到它会中断并顺手改写 `foundry.toml` 的行尾——就按 `contracts/foundry.toml` 的 `[dependencies]` 把四个包放进 `contracts/dependencies/`，目录名必须与 `contracts/remappings.txt` 一致：

```
dependencies/forge-std-1.14.0/
dependencies/wormhole-solidity-sdk-0.1.0/
dependencies/openzeppelin-contracts-5.5.0/
dependencies/openzeppelin-contracts-upgradeable-5.5.0/
```

只需要被编译到的那部分 OpenZeppelin 文件就能跑通（我这里 contracts 35 个、upgradeable 3 个，逐个按钉死的 sha 拉取）。

然后建两个 Foundry 根：`<run>/base` 的 `src` 指向仓库的 `contracts/src`，`<run>/fixed` 的 `src` 指向打了补丁的副本；两个根的 `test/` 放 `publish/tests/` 的内容，`dependencies/` 指向同一份依赖，构建产物落在根自己的 `out/` 与 `cache/`。`src` 可以用目录联接，`test` 必须是根内的物理副本——solc 只接受根内的源文件。

跑（`<run>` 是上面建好的目录）：

```powershell
cd <run>\base;      forge test -vvv     # 9 passed / 4 failed：缺陷成立
cd ..\fixed;        forge test -vvv     # 9 passed / 4 failed：POC 被拒绝
```

自带套件同理，把 `test/` 换成仓库的 `contracts/test/`：

```powershell
cd <run>\repo-base;  forge test          # 600 passed / 2 failed
cd <run>\repo-fixed; forge test          # 588 passed / 14 failed
```

补丁：

```bash
cd <repo root>
git apply --check src_fixed/patches/0001-messagereceiver-reject-zero-emitter.patch
git apply --check src_fixed/patches/0002-basejumpreceiver-require-released-settlement.patch
```

---

## 7. 补丁摘要

| 补丁 | 文件 | 规模 | 变更 |
| --- | --- | --- | --- |
| `0001` | `contracts/src/MessageReceiver.sol` | +6 / −0 | `_onlyAuthorizedEmitter` 增加零地址判断 |
| `0002` | `contracts/src/basejump/BasejumpReceiver.sol` | +92 / −1 | 新增 `attestSettlement`、`setNttManager`、`setPayoutDecimals`、`_inPayoutUnits` 与 4 个追加存储；重写 `_processMessage` 为"扣减结算台账后付款" |

两个补丁都不改变构造参数、不改变 `TransferPayload` 的 wire format，源链合约无需同步升级。补丁 0002 的存储全部追加在 `landing` 之后，符合 UUPS 追加载荷的要求。
