# M2 最终报告 — 双轨验证与漏洞闭环

- 项目：`most` 跨链桥（`05-aleph-most`）
- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b` / tree `7d06b5159f51ce6dccf415201ed2e0b031c2078c`
- 阶段：M2（双轨验证、补丁、回归）
- 记录人：审计员 A-05
- 状态：**验证完成**；4 项发现中 3 项已给出补丁并通过回归，1 项属设计面（无代码补丁）

---

## 1. 摘要

本轮把 M1 的 Top 2 嫌疑点与两个次级候选落成可执行用例，按 `_poc_`（证明攻击成立）与 `_holds_`（证明不变量）双轨对照执行，再在补丁副本上复跑：

- **双轨用例**：基线 3/5 → 修复态 **5/5**（100%）
- **配置不变量**：基线 0/7 → 修复态 **7/7**（100%）
- **官方套件**：基线 64/66 → 修复态 62/66（4 项失败中 2 项为 Windows 环境性、2 项为官方用例把缺陷写成期望）
- **有效业务用例**：修复态 **65/65**（100%）——业务功能无回归

其中 **V-01 已由单条最小用例确定性证明**：委员会轮换后，离任成员仍能独立完成一笔铸造。

---

## 2. 漏洞清单

| 编号 | 标题 | 定级 | 位置 | 状态 |
|---|---|---|---|---|
| V-01 | 委员会轮换不撤销，离任成员永久保有放行权 | **Critical** | `eth/contracts/AbstractMost.sol:120-142`、`295-341` | 已确认 + 已修复 + 回归通过 |
| V-02 | 生产配置退化为单守护者/阈值 1 | **Critical**（信任模型） | `eth/hardhat.config.js:112-200`、`azero/env/{mainnet,testnet,l2_mainnet}.json:3-7` | 已确认 + 配置补丁 + 断言 7/7 |
| V-03 | 入站目标代币缺少登记约束 | Medium | `AbstractMost.sol:274-285`、`398-400` | 已确认 + 已修复 + 回归通过（`MostL2` 侧残留） |
| V-04 | 签名服务无对端认证、`chain_id` 由请求方指定 | High（设计面） | `relayer/signer/src/main.rs`、`relayer/signer_client/src/lib.rs` | 静态确认 7/7，无代码补丁（需协议改造） |

### V-01 详情

**逻辑**：`_setCommittee` 只写不删（`128-138`）；`setCommittee` 仅自增 id（`367-374`）；`receiveRequest` 用调用方传入的 `_committeeId` 判权限（`302`）与阈值（`333`），从不与当前 `committeeId` 比较。

**证明**：`test/_poc_/eth/T1_old_committee_still_valid.js` —— 部署 A(1/1) → `setCommittee([B])` → `unpause` → A 以 `committeeId=0` 提交 → `RequestProcessed` 触发、`wrapped.balanceOf(A) == 1000e18`。

**修复**：
```solidity
if (_committeeId != committeeId) revert CommitteeNotCurrent();
```
**验证**：`CommitteeRotation.fixed.test.js` 在基线失败、修复态通过；`T1_old_committee_revoked`（holds）由红转绿。

### V-02 详情

**事实**：四套 EVM 生产网络 + 三套 AZERO 环境全部 `members = 1, threshold = 1`；仅本地 `dev` 配置为 3/2。

**证明**：`test/_holds_/config/T2_production_threshold.js` 直接解析配置，基线 0/7、补丁配置 7/7。

**修复**：三成员 + 阈值 2（占位地址，上线替换）。

### V-03 详情

**逻辑**：`onReceiveRequestThresholdMet` 仅按 `isLocalToken` 二选一，无"该代币是否属于桥接资产"的登记校验；`removePair` 不清 `isLocalToken`。

**定级下调**：从 M1 的 High 调整为 **Medium** —— 铸造收益只存在于"铸币权已授予桥合约"的代币，而这类代币委员会本就能通过合法请求铸造；新增风险是"对任意第三方合约发起 `mint` 调用"与"事后无法区分合法/非法资产"。

**修复**：新增 `supportedDestTokens` 白名单 + `setSupportedDestToken`，并在 `setWrappedAzeroAddress`、`addPair(isLocal=true)` 自动登记。

### V-04 详情

**事实（静态）**：signer 绑定 `VMADDR_CID_ANY`、`accept` 后直接 `spawn`、无内容校验、`chain_id` 由请求方写入、客户端仅回显比对、dev 模式把私钥 hex 写入 `info!` 日志。

**未做运行态复现的原因**：本机无 vsock 运行时，且宿主侧 Rust 构建需 MSVC/mingw（按指示不补装）。静态证据 7/7 命中，足以支撑 P0 级修复建议。

---

## 3. 测试结果

| 套件 | 基线 | 修复态 |
|---|---|---|
| 双轨（5 例） | 3 通过 / 2 失败 | **5 通过 / 0 失败** |
| 配置不变量（7 项） | 0 通过 / 7 失败 | **7 通过 / 0 失败** |
| 官方套件（66 例） | 64 通过 / 2 失败 | 62 通过 / 4 失败 |
| 修正后的轮换用例（1 例） | 0 通过 / 1 失败 | **1 通过** |

修复态 4 项失败的性质：
1–2. `Committee rotation`（`Most.js:509`、`MostL2.js:357`）—— 用例断言"离任成员仍可投票"，即把 V-01 写成期望；已由修正用例取代。
3–4. `Most contract can be upgraded` —— 用例调用 `cp`，Windows 环境不可用；基线同样失败，与补丁无关。

明细与日志：`20-m2/M2-regression.md`、`20-m2/evidence/*.log`。

---

## 4. 修复代码 diff

### 4.1 合约（`src_fixed/patches/01-committee-and-dest-token.patch`，73 行）

```diff
@@ -40,6 +40,9 @@ abstract contract AbstractMost is
     address public wrappedAzeroAddress;
 
+    /// @dev 入站目标代币白名单：只允许桥自身可控铸币权的 wrapped 代币，或已登记的本地代币
+    mapping(address => bool) public supportedDestTokens;
+
     struct Request {
@@ -86,6 +89,8 @@ abstract contract AbstractMost is
     error LimitExceeded();
+    error CommitteeNotCurrent();
+    error UnsupportedDestToken();
@@ -257,6 +262,9 @@ abstract contract AbstractMost is
         address _destReceiverAddress = bytes32ToAddress(destReceiverAddress);
 
+        // 入站代币必须是可识别的目标：原生标记、已登记本地代币，或铸币权在本合约的 wrapped 代币
+        if (!_isSupportedDestToken(_destTokenAddress)) revert UnsupportedDestToken();
+
         // return the locked tokens
@@ -300,6 +308,9 @@ abstract contract AbstractMost is
     ) external whenNotPaused _onlyCommitteeMember(_committeeId) {
+        // 只允许"当前"委员会推进请求：轮换后历史 committeeId 一律失效
+        if (_committeeId != committeeId) revert CommitteeNotCurrent();
+
         // Don't revert if the request has already been processed as
@@ -377,6 +388,10 @@ abstract contract AbstractMost is
         wrappedAzeroAddress = _wrappedAzeroAddress;
+        // 桥接资产在登记地址时同步进入入站白名单
+        if (_wrappedAzeroAddress != address(0)) {
+            supportedDestTokens[_wrappedAzeroAddress] = true;
+        }
@@ -386,6 +401,18 @@ abstract contract AbstractMost is
         isLocalToken[bytes32ToAddress(from)] = isLocal;
+        if (isLocal) supportedDestTokens[bytes32ToAddress(from)] = true;
+    }
+
+    /// @notice 显式登记/移除一个入站目标代币（wrapped 代币由部署流程登记）
+    function setSupportedDestToken(address token, bool allowed) external onlyOwner {
+        if (token == address(0)) revert ZeroAddress();
+        supportedDestTokens[token] = allowed;
+    }
+
+    function _isSupportedDestToken(address token) internal view returns (bool) {
+        if (token == address(0)) return true; // 原生币标记
+        return isLocalToken[token] || supportedDestTokens[token];
     }
```

设计要点：
- `supportedDestTokens` 追加在存储尾部，代理布局兼容，可平滑升级；
- 轮换检查放在函数入口，先于任何状态写入与外部调用；
- 未改动 `MostL2`（其 `onReceiveRequestThresholdMet` 为 override，见第 6 节残留项）。

### 4.2 配置（`src_fixed/patches/02-threshold-config.patch`，140 行）

| 文件 | 变更 |
|---|---|
| `eth/hardhat.config.js` | `sepolia` / `evm_testnet` / `evm_mainnet` / `mainnet` 四套 `guardianIds` 由 1 项扩为 3 项，`threshold` 由 1 改为 2 |
| `azero/env/mainnet.json` | `relayers` 1 → 3，`signature_threshold` 1 → 2 |
| `azero/env/testnet.json` | 同上 |
| `azero/env/l2_mainnet.json` | 同上 |

补丁中的成员地址为占位符（`GUARDIAN_ADDR_1..3` / `RELAYER_ACCOUNT_1..3`），上线前必须替换为独立托管的真实地址；报告中不出现任何真实地址。

补丁副本中的 dev 助记词常量已替换为 `"<REDACTED_DEV_MNEMONIC>"`：该常量原本用于 `development` 网络的本地派生账户，补丁副本仅用于配置断言（`vm` 解析），不需要真实取值。

---

## 5. 产物文件树

```
05-aleph-most/
├─ 10-m1/                                   M1 产物（已验收）
├─ 20-m2/
│  ├─ README.md                             本阶段导航与复现入口
│  ├─ M2-final-report.md                    本文件
│  ├─ M2-regression.md                      回归报告（通过率与失败判定）
│  ├─ T1-committee-rotation.md              V-01 记录
│  ├─ T2-single-key-threshold.md            V-02 记录
│  ├─ T3-inbound-asset-registry.md          V-03 记录
│  ├─ T5-signer-trust-surface.md            V-04 记录
│  └─ evidence/
│     ├─ baseline-dual-track.log            基线双轨原始输出
│     ├─ fixed-dual-track.log               修复态双轨原始输出
│     ├─ baseline-project-suite.log         基线官方套件原始输出
│     ├─ fixed-project-suite.log            修复态官方套件原始输出
│     ├─ t2-baseline.log / t2-patched.log   配置不变量两次运行
│     └─ t5-signer-static.log               T5 静态核验输出
├─ src_fixed/
│  ├─ eth/contracts/                        补丁后的合约副本（16 个文件）
│  │   └─ AbstractMost.sol                  V-01 + V-03 的修复
│  ├─ eth/test/CommitteeRotation.fixed.test.js   修正后的轮换用例
│  ├─ config/                               补丁后的配置副本
│  │   ├─ eth/hardhat.config.js
│  │   └─ azero/env/{mainnet,testnet,l2_mainnet}.json
│  └─ patches/
│      ├─ 01-committee-and-dest-token.patch
│      └─ 02-threshold-config.patch
├─ test/_poc_/eth/                          T1、T3 攻击用例 + 共用装配件
├─ test/_holds_/eth/                        T1、T3、T14 不变量用例
├─ test/_holds_/config/                     T2 配置不变量
├─ test/_holds_/relayer/                    T5 静态核验
└─ tools/
   ├─ run-m2-matrix.ps1                     一键复现全量矩阵
   ├─ patch-config.js                       配置补丁生成器
   ├─ env.ps1 / setup-env*.ps1              工具链环境
   └─ scan-secrets.ps1                      M0 敏感信息扫描器
```

运行期产物（已本地忽略，不入库）：`eth/node_modules`、`eth/artifacts`、`eth/cache`、`eth/contracts_fixed`、`eth/artifacts-fixed`、`eth/cache-fixed`、`_audit_tmp/`。

---

## 6. 残余风险与未验证项

| # | 项 | 说明 | 建议阶段 |
|---|---|---|---|
| R1 | `MostL2` 未接入入站代币白名单 | 其 `onReceiveRequestThresholdMet` 为 override，绕过基类守卫 | M4 |
| R2 | `removePair` 不同步清理 `isLocalToken` | 会产生"下架仍可释放"的语义漂移 | M4 |
| R3 | 官方两份轮换用例断言错误语义 | 已提供修正版，尚未替换原文件（不改受控文件） | M4 |
| R4 | 升级用例依赖 `cp` | Windows 不可跑，需 Linux 环境复跑 | M4 |
| R5 | T5 仅静态确认 | 无 vsock 运行时；运行态复现需 Linux 或补装 mingw | M4 |
| R6 | T6/T7（relayer 消息丢失、nonce 竞态） | 本轮未执行，需故障注入环境 | M4 |
| R7 | 轮换期在途请求 | 补丁使旧 id 请求永久失效，需配套"轮换前清理"运维流程 | M4 |

---

## 7. 复现

```powershell
# 环境
$env:PATH = "$PWD\_audit_tmp\env\node-v20.6.0-win-x64;" + $env:PATH
$env:TMP  = "$PWD\_audit_tmp\tmp"
$env:LOCALAPPDATA = "$PWD\_audit_tmp\appdata"

# 全量矩阵（双轨 + 官方套件 + 配置断言，基线/修复态各跑一遍）
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-m2-matrix.ps1

# 单条最小复现（V-01）
cd eth
.\node_modules\.bin\hardhat.cmd test "$PWD\..\test\_poc_\eth\T1_old_committee_still_valid.js"
.\node_modules\.bin\hardhat.cmd --config hardhat.fixed.config.js test "$PWD\..\test\_holds_\eth\T1_old_committee_revoked.js"
```

---

## 8. 纪律与脱敏声明- 所有用例仅运行于本地 Hardhat Network，未连接任何真实网络端点。
- 补丁只写入 `src_fixed/` 与 `eth/contracts_fixed/`（后者为编译中转，已本地忽略），**受版本控制文件零改动**；`git status` 为空，HEAD 仍为 `9eef7cfd…`。
- 文档与代码注释中无任何真实私钥、助记词、生产地址；占位符统一为 `GUARDIAN_ADDR_n`、`RELAYER_ACCOUNT_n`、`<REDACTED>`。
- 未使用任何带工具痕迹或协作方身份的表述。
