# 跨链桥 `most` 安全审计终版报告

| 项 | 内容 |
|---|---|
| 审计对象 | `aleph-zero-foundation/most`（EVM ⇄ Aleph Zero 双向跨链桥） |
| 审计基线 | `9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`（`master`，tree `7d06b515…`） |
| 审计阶段 | M0 基线冻结 → M1 接口与信任边界 → M2 双轨验证 → M3 收尾与终版 |
| 交付形态 | 基线包、威胁模型、可执行双轨用例、修复补丁、回归记录、本报告 |
| 记录人 | 审计员 A-05 |
| 结论 | 4 项发现（2 项 Critical、1 项 Medium、1 项 High），3 项已修复并回归通过，1 项属设计面 |

---

## 1. 执行摘要

本次审计围绕"跨链消息的放行权"展开。桥的技术结构是：源链销毁或锁定资产并发出 `CrosschainTransferRequest`，链下中继器转发，目标链由委员会成员逐笔投票，达阈值后铸造或释放资产。因此系统的全部安全性收敛到两个问题：**谁有权放行**，以及**放行权能否被收回**。

审计结论是：合约层的多签机制设计完整，但存在两处使该机制失效的实现与配置问题。

1. **V-01（Critical）**：EVM 侧委员会轮换不撤销。委员会成员集合以"追加"方式存储，`receiveRequest` 只校验"调用方是否属于参数给定的那一届委员会"，从不校验该届是否为当前届。结果是任何一名历史成员（哪怕已离任、密钥已泄露）都能独立构造并放行一笔全新的跨链请求，无上限铸造或释放资产。ink! 侧的对应实现是"整体替换"，语义正确，构成对照证据。
2. **V-02（Critical，信任模型）**：仓库内四套 EVM 生产网络配置与三套 AZERO 环境配置全部为"单成员 + 阈值 1"，仅本地开发配置使用 3/2。多签保护在代码层存在、在部署层不存在。

两项叠加后，桥的安全边界等价于单一 EOA 私钥的保密性。此外发现入站目标代币缺少登记约束（V-03，Medium，L1 与 L2 均已修复）与签名服务的信任边界缺陷（V-04，High，设计面，需协议改造）。

在修复副本上，安全用例通过率由 26.7% 提升至 100%，业务用例保持 100% 通过（63/63，剔除 2 项 Windows 环境性失败与 2 项"把缺陷写成期望"的官方用例后）。

---

## 2. 审计范围与方法

### 2.1 范围

| 层 | 组件 |
|---|---|
| EVM 桥（L1） | `AbstractMost`、`Most`、`WrappedToken`、`TransferLimit` |
| EVM 桥（L2） | `MostL2`（含 `StableSwap` 交互路径） |
| ink! 桥 | `most`、`most-l2`、`token`、`advisory`、`oracle`、`ownable2step`（静态审查） |
| 链下 | `relayer`（8 个 tokio 任务）、`signer`（vsock）、`signer_client`、Redis 游标（静态审查 + 配置审查） |
| 部署配置 | `eth/hardhat.config.js`、`azero/env/*.json` |

不在范围：`WETH9`、`USDT`、`StableSwap`、OpenZeppelin、`@chainlink/contracts`、`aleph_client` 等上游实现的自身缺陷（仅评估集成方式）。

### 2.2 方法

采用四阶段、双轨对照的方法：

- **M0 基线与隔离**：冻结 commit 与 tree 对象，为 15 个依赖锁文件建立 SHA-256 指纹；建立与仓库隔离的工作台；对全部受控文件做敏感信息扫描（输出掩码），并把"敏感面"登记为后续信任边界分析的输入。
- **M1 结构与边界**：逐函数建立入口表（可见性、payable、权限检查、状态写入、外部调用、行号），绘制组件与数据流图，划分 Z0–Z7 信任分区，用 STRIDE 归纳 9 类攻击面。
- **M2 双轨验证**：每个攻击面配一对用例 —— `_poc_` 证明"攻击能否成立"，`_holds_` 证明"状态不变量是否被守住"。两条轨道使用同一组参数、同一套部署，走恶意与正常两条路径，从而区分"设计如此"与"实现失误"。
- **M3 收尾**：补齐 L2 同构修复与状态同步修复，在补丁副本上复跑全量矩阵，出终版结论。

补丁验证只在副本上进行（`src_fixed/`），受版本控制文件零改动；被测合约经编译到独立产物目录，通过独立 Hardhat 配置切换，保证"基线"与"修复态"可重复对照。

---

## 3. 发现详情

### V-01 委员会轮换不撤销，离任成员永久保有放行权

| 项 | 内容 |
|---|---|
| 定级 | **Critical** |
| 位置 | `eth/contracts/AbstractMost.sol:120-142`（写入）、`295-341`（放行）、`426-431`（成员判定） |
| 影响 | 桥控铸币权的全部 wrapped 资产无上限增发；合约内锁定的本地代币与原生币可被提走 |
| 前置条件 | 持有任一历史委员会成员地址的私钥 |

**逻辑链**。委员会成员以 `committee[keccak256(committeeId, member)] = true` 写入，`setCommittee` 仅自增 `committeeId` 后再次写入，旧条目从不删除。`receiveRequest` 的准入判定是 `_onlyCommitteeMember(_committeeId)`，阈值取 `signatureThreshold[_committeeId]` —— 两者都只看调用方传入的那一届，从不与当前 `committeeId` 比较。由于请求哈希包含 `committeeId`、且 `requestNonce` 由调用方自由给定，离任成员可以自选 nonce 构造全新请求并自行满足旧阈值。

**对照证据**。ink! 侧 `set_committee` 执行 `self.committees = committee_set;`，映射整体替换，旧届成员资格被真正清除。同一产品两条链的撤销语义相反，说明 EVM 侧为实现遗漏。

**自有测试的反证**。仓库自带用例 `eth/test/Most.js:509`「Committee rotation」显式断言：轮换后，旧委员会成员（`committeeId = 0`）仍能成功投票。即该缺陷已被写进测试期望，而非被测试发现。

**双轨对比**

| 用例 | 基线 | 修复态 |
|---|---|---|
| `_poc_/T1_old_committee_still_valid` | 通过 —— 离任成员完成铸造，`balanceOf = 1000e18` | 通过（断言 revert，攻击被拦） |
| `_holds_/T1_old_committee_revoked` | **失败** —— `Expected transaction to be reverted` | 通过（旧 id 被拒，当前委员会正常放行） |
| `CommitteeRotation.fixed.test.js`（修正期望） | 失败 | 通过 |

**修复**（`AbstractMost.sol`，+3 行）

```solidity
) external whenNotPaused _onlyCommitteeMember(_committeeId) {
    if (_committeeId != committeeId) revert CommitteeNotCurrent();
```

存储布局不变，可直接升级。残余影响：轮换前已收集部分签名的在途请求将永久失效，需配套"轮换前清理在途请求"的运维流程。

---

### V-02 生产配置退化为单守护者／阈值 1

| 项 | 内容 |
|---|---|
| 定级 | **Critical**（信任模型与部署基线） |
| 位置 | `eth/hardhat.config.js:112-122 / 141-150 / 168-177 / 195-200`；`azero/env/{mainnet,testnet,l2_mainnet}.json:3-7` |
| 影响 | 单把私钥即可完成跨链放行；多签阈值形同虚设 |
| 前置条件 | 该私钥泄露或被内部滥用 |

**事实**：四套 EVM 生产网络（`sepolia`、`evm_testnet`、`evm_mainnet`、`mainnet`）的 `deploymentConfig.guardianIds` 均为单元素数组、`threshold` 均为 1；三套 AZERO 环境（`mainnet`、`testnet`、`l2_mainnet`）的 `relayers` 均为单元素、`signature_threshold` 均为 1。仅 `azero/env/dev.json` 与 Hardhat `development` 使用 3 成员 / 阈值 2。

**双轨对比**

| 运行 | 配置根 | 结果 |
|---|---|---|
| 基线 | 仓库根 | **0 / 7 通过** |
| 修复态 | `src_fixed/config` | **7 / 7 通过** |

断言为三条同时成立：成员数 ≥ 3、阈值 ≥ 2 且 ≤ 成员数、成员地址互不重复（AZERO 侧另要求 `dev === false`）。

**修复**：四套 EVM 配置与三套 AZERO 环境改为 3 成员 / 阈值 2；成员地址以 `GUARDIAN_ADDR_n`、`RELAYER_ACCOUNT_n` 占位，上线前替换为独立托管地址。补丁另将 dev 助记词常量替换为 `<REDACTED_DEV_MNEMONIC>`，避免该常量随交付物流转。

**说明**：该项不是合约缺陷，而是部署基线缺陷，安全建议中单列，不与代码缺陷合并计分。

---

### V-03 入站目标代币缺少登记约束（含 L2 绕过与下架同步）

| 项 | 内容 |
|---|---|
| 定级 | **Medium** |
| 位置 | `AbstractMost.sol:248-288`（放行分支）、`398-400`（下架）；`MostL2.sol:154-183`（override） |
| 影响 | 委员会可令桥对任意合约发起 `mint(address,uint256)`；下架资产仍可按旧语义释放；事后无法从链上区分合法/非法资产 |

**逻辑**。放行时目标代币只按 `isLocalToken` 二选一：非本地走 `mint`，本地走 `transfer`，没有任何"该代币是否为桥接资产"的登记校验。`MostL2` 的 `onReceiveRequestThresholdMet` 是 override，绕过基类逻辑，同样没有守卫。`removePair` 只删 `supportedPairs`，不清 `isLocalToken`，导致下架后代币仍被视为本地代币。

**定级下调说明**（M1 初评 High → M2 定 Medium）。铸造收益只存在于"铸币权已授予桥合约"的代币，而这类代币委员会本就能通过一笔看似合法的请求铸造，因此该缺口不增加对这些资产的攻击收益。新增风险是"对任意第三方合约发起 mint 调用"与"资产可审计性缺失"，故定级为 Medium。

**双轨对比**

| 用例 | 基线 | 修复态 |
|---|---|---|
| `_poc_/T3_unregistered_desttoken_mint`（L1） | 通过 —— 未登记代币被铸造 | 通过（断言 revert） |
| `_holds_/T3_desttoken_must_be_registered`（L1） | **失败** | 通过（未登记被拒、已登记正常） |
| `_poc_/T3b_mostl2_unregistered_token`（L2） | 通过 —— 未登记代币经 L2 被铸造 | 通过（断言 revert） |
| `_holds_/T3b_mostl2_registry`（L2） | **失败** | 通过（bazero 正常、rogue 被拒） |
| `_holds_/T4_removePair_sync` | **失败** —— `expected true to equal false` | 通过 |

**修复**（`AbstractMost.sol` + `MostL2.sol`，合计 +15 行）

```solidity
mapping(address => bool) public supportedDestTokens;   // 追加在存储尾部，代理布局兼容

function setSupportedDestToken(address token, bool allowed) external onlyOwner { ... }

function _isSupportedDestToken(address token) internal view returns (bool) {
    if (token == address(0)) return true;              // 原生币标记
    return isLocalToken[token] || supportedDestTokens[token];
}

// 放行入口（L1）
if (!_isSupportedDestToken(_destTokenAddress)) revert UnsupportedDestToken();
// 放行入口（L2 override）
if (!_isSupportedDestToken(_destTokenAddress)) revert UnsupportedDestToken();

// 自动登记，避免既有部署流程失效
setWrappedAzeroAddress → supportedDestTokens[addr] = true;
MostL2.initialize     → supportedDestTokens[_bAzeroAddress] = true;
addPair(isLocal=true) → supportedDestTokens[token] = true;

// 下架同步
removePair: isLocalToken[token] = false; supportedDestTokens[token] = false; emit PairRemoved(from);
```

---

### V-04 签名服务的信任边界缺陷

| 项 | 内容 |
|---|---|
| 定级 | **High**（设计面） |
| 位置 | `relayer/signer/src/main.rs`（监听与签名）、`relayer/signer_client/src/lib.rs`（客户端）、`relayer/relayer/src/main.rs`（密钥派生与日志） |
| 影响 | 可达 vsock 的任意进程可取得"守护者身份"的合法签名；与 V-02 组合即等价于全桥控制权 |

**事实（静态确认 7/7）**

| 编号 | 断言 |
|---|---|
| 1 | signer 绑定 `VMADDR_CID_ANY`，接受任意来源连接 |
| 2 | `accept` 后直接 `spawn`，无对端 CID 白名单 |
| 3 | `chain_id` 由请求方指定，非本地配置 |
| 4 | 签名前不校验目标合约 / 金额 / 委员会 |
| 5 | 客户端不独立验签，仅比对回显字段 |
| 6 | dev 模式将私钥 hex 写入 `info!` 日志 |
| 7 | 存在硬编码 dev 助记词常量 |

**验证方式说明**：本机无 vsock 运行时，且链下组件宿主侧构建需 MSVC 或 mingw-w64 工具链；按委托要求不为该项反复调整环境，故以源码结构断言替代运行态复现。断言可确认"缺少哪些检查"，不能确认"利用时序"。

**建议（不提供代码补丁，属协议改造）**：signer 侧维护 CID/公钥白名单；`chain_id`、目标合约、金额上限来自本地配置并与请求比对；请求携带单调递增 id 并留审计日志；移除 dev 私钥日志；客户端独立验签。

---

## 4. 修复补丁摘要

| 补丁 | 文件 | 变更量 | 内容 |
|---|---|---|---|
| `01-committee-and-dest-token.patch` | `AbstractMost.sol` | +34 | 委员会时效性校验、入站代币白名单、登记接口、下架同步、`PairRemoved` 事件、两个自定义错误 |
| | `MostL2.sol` | +8 | override 内同构守卫、初始化登记 `bAzeroAddress` |
| `02-threshold-config.patch` | `hardhat.config.js` | 4 处 | 四套生产网络 3 成员 / 阈值 2 |
| | `azero/env/{mainnet,testnet,l2_mainnet}.json` | 3 处 | 3 中继 / 阈值 2，附占位说明 |

合计 120 行 diff，无删除既有逻辑（除 `removePair` 补充清理与 dev 助记词占位替换）。

补丁副本中的地址类常量已全部占位符化：成员地址 `GUARDIAN_ADDR_n` / `RELAYER_ACCOUNT_n`，原有 wAZERO 与 WETH 地址 `REDACTED_WAZERO_L1_n` / `REDACTED_EVM_ADDR_n`，dev 助记词 `REDACTED_DEV_MNEMONIC`。因此补丁副本可直接用于结构审阅与配置断言，实际部署前需回填真实值。

---

## 5. 测试与覆盖

### 5.1 双轨结果

| 套件 | 基线 | 修复态 |
|---|---|---|
| 双轨用例（8 例） | 4 通过 / 4 失败 = 50.0% | **8 / 8 = 100%** |
| 配置不变量（7 项） | 0 / 7 = 0% | **7 / 7 = 100%** |
| 官方套件（66 例） | 64 通过 / 2 失败 | 62 通过 / 4 失败 |
| 修正后的轮换用例（1 例） | 0 / 1 | **1 / 1** |
| **安全用例合计（A+B，15 项）** | 4 / 15 = **26.7%** | 15 / 15 = **100%** |
| **全量（A+B+C，81 例）** | 68 / 81 = **84.0%** | 77 / 81 = **95.1%** |
| **有效业务用例** | 64 / 65 = 98.5% | **63 / 63 = 100%** |

修复态 4 项失败的逐条判定：

| 失败用例 | 位置 | 性质 |
|---|---|---|
| `Committee rotation` | `eth/test/Most.js:509` | 用例断言"离任成员仍可投票"，即把 V-01 写成期望；已由修正用例取代 |
| `Committee rotation` | `eth/test/MostL2.js:357` | 同上（L2 侧同一模式） |
| `Most contract can be upgraded` | `eth/test/Most.js:704` | 环境性：用例调用 `cp`，Windows 不可用；基线同样失败 |
| `Most contract can be upgraded` | `eth/test/MostL2.js:434` | 同上 |

### 5.2 覆盖范围

| 组件 | 覆盖方式 | 状态 |
|---|---|---|
| `AbstractMost`（经 `Most`） | 双轨 8 例 + 官方 66 例 | 已覆盖 |
| `AbstractMost`（经 `MostL2`） | 双轨 1 例（L2 守卫）+ 官方用例 | 已覆盖（原生 swap 路径仅官方用例覆盖） |
| `WrappedToken` | 官方用例 + 双轨铸造断言 | 已覆盖 |
| `TransferLimit` | 官方用例 | 已覆盖（语义问题见 6.3） |
| `Token` / `WETH9` / `USDT` | 官方用例 | 已覆盖（辅助合约） |
| ink! 合约 | 仅 M1 静态结构审查 | **未执行**（无 `drink!` 运行环境） |
| relayer / signer | 静态结构断言 7 项 | **部分**（无 vsock 运行时） |
| `StableSwap` 交互 | 官方 `MostL2` 用例 | 部分（未做对抗性用例） |

### 5.3 可复现性

环境：Node.js 20.6.0、Hardhat 2.22.8、solc 0.8.20 / 0.4.18（本地缓存）。
一键复现：`tools/run-m2-matrix.ps1`，依次执行双轨（基线 / 修复态）、官方套件（基线 / 修复态）、配置断言（基线 / 补丁），输出写入 `20-m2/evidence/`。

---

## 6. 整体安全建议

按优先级排列，前三条建议直接决定桥的资产安全。

### 6.1 立即执行（P0）

1. **上线前修复 V-01**：`receiveRequest` 增加当前届校验；并对已部署合约安排升级，逐届核对历史 `committeeId` 的使用情况。
2. **上线前修复 V-02**：所有对外网络改为不少于 3 成员、阈值不少于 2；成员独立托管（硬件钱包或 HSM），禁止同源派生。仓库中 `azero/env/dev.json` 的 `//Alice` 式派生不得进入生产。
3. **密钥流程**：轮换必须"先 halt → 清理/作废在途请求 → 更新委员会 → 验证 → unhalt"；轮换后旧成员密钥按泄露处置（销毁或转移剩余资产）。

### 6.2 短期执行（P1）

4. **signer 加固**（V-04）：CID/公钥白名单、`chain_id` 与目标合约来自本地配置、请求 id 单调递增、移除私钥日志与 dev 助记词常量。
5. **入站白名单**（V-03）：部署流程显式登记每个桥接资产；`removePair` 同步清理语义并发事件。
6. **监控**：对 `RequestProcessed` 中出现的旧 `committeeId`、非白名单 `destToken`、异常 `requestNonce` 建立告警；对 `CommitteeUpdated`、`PairRemoved`、`CodeUpgraded` 类事件建立审计留痕。

### 6.3 中期治理（P2）

7. **管理面收敛**：`set_code` / `recover_*` / `setFlatFee` 当前不要求停机且多数不发事件。建议：高危管理动作强制 `halted`、发事件、引入 timelock 或治理多签。
8. **限额语义澄清**：`TransferLimit` 实际是"最小额"而非"上限"，且 `checkTransferAllowed` 用 `try/catch` 吞掉异常（fail-open），价格源故障即限额失效。若业务需要风控上限，应新增独立的累计额度模块，并改为 fail-closed 或至少发事件。
9. **原生资产路径**：`MostL2` 在 swap 失败时把 bazero（12 位小数）直接付给期待原生币的收款人。建议改为"保留在合约内 + 事件 + 治理提取"，避免资产种类错配。
10. **链下幂等**：`azero→eth` 方向单事件失败仍封块（`handlers/azero.rs:292-302`），会丢消息。建议失败事件进入显式重试表，而非随块推进。
11. **ink! 侧复核**：本轮未执行 `drink!` 测试，建议补做，重点验证 `set_committee` 替换后的旧 `pending_requests` 处理与 `recover_azero` 的专款边界。

---

## 7. 残余风险与未验证项

| 项 | 说明 | 处置 |
|---|---|---|
| ink! 运行态 | 无 `drink!` 执行环境，仅静态审查 | M4 补测 |
| relayer 运行态 | 无 vsock 运行时 | 静态确认 + 建议 |
| 升级用例 | 依赖 `cp`，Windows 不可跑 | Linux 环境复跑 |
| 官方轮换用例 | 断言错误语义，未替换受控文件 | 以 `CommitteeRotation.fixed.test.js` 交付，建议项目方合并 |
| 轮换在途请求 | 补丁使旧 id 请求失效 | 需运维流程配套 |
| 配置占位地址 | 补丁中的成员地址为占位符 | 上线前替换 |
| `StableSwap` 对抗性测试 | 未构造池子失衡场景 | 后续专项 |

---

## 8. 附录

### 8.1 交付物索引

| 类别 | 路径 |
|---|---|
| 基线包（commit/tree/锁文件指纹/敏感扫描） | `00-m0/` |
| 接口与资产清单 | `10-m1/interface-asset-inventory.md` |
| 信任边界与数据流 | `10-m1/trust-boundaries.md` |
| 威胁模型（STRIDE） | `10-m1/stride-threat-model.md` |
| 双轨矩阵 | `10-m1/M1-test-matrix.md` |
| 验证记录（4 份） | `20-m2/T1-*.md`、`T2-*.md`、`T3-*.md`、`T5-*.md` |
| 回归报告 | `20-m2/M2-regression.md` |
| 双轨用例 | `test/_poc_/eth/`、`test/_holds_/{eth,config,relayer}/` |
| 修复补丁与副本 | `src_fixed/` |
| 原始日志 | `20-m2/evidence/` |

### 8.2 复现命令

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-m2-matrix.ps1

# 单条最小复现（V-01）
cd eth
.\node_modules\.bin\hardhat.cmd test "$PWD\..\test\_poc_\eth\T1_old_committee_still_valid.js"
.\node_modules\.bin\hardhat.cmd --config hardhat.fixed.config.js test "$PWD\..\test\_holds_\eth\T1_old_committee_revoked.js"
```

### 8.3 声明

- 全部用例仅在本地 Hardhat Network 执行，未连接任何真实网络端点。
- 报告与用例中不含任何真实私钥、助记词、生产地址或节点 IP；占位符统一为 `<REDACTED>`、`GUARDIAN_ADDR_n`、`RELAYER_ACCOUNT_n`、`TOKEN_ADDR`、`RPC_URL`。
- 审计期间未修改受版本控制文件；基线 commit 与 tree 对象未发生变化。
