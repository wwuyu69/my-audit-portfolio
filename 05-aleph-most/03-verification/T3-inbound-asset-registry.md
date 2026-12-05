# T3 验证记录 — 入站目标代币缺少登记约束

- 基线：`9eef7cfd…`
- 用例：`test/_poc_/eth/T3_unregistered_desttoken_mint.js`、`test/_holds_/eth/T3_desttoken_must_be_registered.js`
- 补丁：`src_fixed/patches/01-committee-and-dest-token.patch`
- 结论：**CONFIRMED（Medium — 低于 M1 初评的 High，理由见第 4 节）**

---

## 1. 漏洞逻辑

`receiveRequest` 达阈值后调用 `onReceiveRequestThresholdMet`，其中目标代币只按 `isLocalToken` 二选一（`AbstractMost.sol:274-285`）：

- `isLocalToken[token] == false` → 调 `IWrappedToken(token).mint(receiver, amount)`；
- 否则 → `token.transfer(receiver, amount)`。

**没有任何登记检查**：`destTokenAddress` 只要被委员会写进请求，就会被执行。链上没有"哪些代币是桥接资产"的白名单，也没有"该代币的铸币权是否属于本合约"的校验。`removePair` 只删 `supportedPairs`、不清 `isLocalToken`（`398-400`），进一步放大语义漂移。

---

## 2. 双轨结果

| 用例 | 基线 | 修复态 |
|---|---|---|
| `_poc_/T3_unregistered_desttoken_mint` | **通过**（未登记代币被铸造 1000 单位） | 通过（断言 revert，攻击被拦） |
| `_holds_/T3_desttoken_must_be_registered` | **失败** — `Expected transaction to be reverted` | **通过**（未登记被拒；已登记路径正常铸造） |

修复态下同时验证了"业务不误伤"：显式登记后的 wrapped 代币仍可正常铸造（`RequestProcessed` 事件 + 余额断言）。

---

## 3. 补丁

```solidity
mapping(address => bool) public supportedDestTokens;   // 追加在存储尾部，保持代理布局兼容

function setSupportedDestToken(address token, bool allowed) external onlyOwner { ... }
function _isSupportedDestToken(address token) internal view returns (bool) {
    if (token == address(0)) return true;              // 原生币标记
    return isLocalToken[token] || supportedDestTokens[token];
}
```

并在两处自动登记，避免破坏既有部署流程：
- `setWrappedAzeroAddress` 同步登记 wAZERO；
- `addPair(from,to,isLocal=true)` 同步登记本地代币。

`onReceiveRequestThresholdMet` 入口处加一行守卫：`if (!_isSupportedDestToken(_destTokenAddress)) revert UnsupportedDestToken();`

---

## 4. 定级下调的理由（M1 High → M2 Medium）

M2 在构造 PoC 时确认了攻击的实际收益边界：

1. 铸造成功需要目标代币把铸币权授予桥合约（`minterBurner == Most`）。若代币不授予，`mint` 直接 revert，攻击无效。
2. 对"已授予铸币权的代币"（即正常桥接资产），委员会本来就能通过一笔看似合法的请求铸造 —— 因此本缺口**不额外增加**对这些资产的攻击收益。
3. 真正的新增风险是两类：
   - 桥接资产之外的第三方合约被桥以 `mint(address,uint256)` 调用（可能触发非预期副作用）；
   - 运维层无法从链上区分"已登记桥接资产"与"临时起意铸造的资产"，事后取证困难。

因此定级下调为 **Medium**，性质是"缺少资产登记语义 + 可观测性缺口"，而非直接的资产窃取通道。

---

## 5. 残余风险

1. **`MostL2` 未被覆盖**：`MostL2.onReceiveRequestThresholdMet` 是 override（`MostL2.sol:154-183`），不经过基类守卫，ETH 侧 L2 桥仍缺少登记约束。补丁未改 L2（避免影响其 swap/释放语义），列入 M4。
2. **`isLocalToken` 与 `supportedPairs` 不同步**：`removePair` 不清 `isLocalToken`，建议在 `removePair` 中一并清理并发出事件。
3. **登记本身是中心化动作**：`setSupportedDestToken` 为 `onlyOwner`，需配合 T2 的多签治理。

---

## 6. 收尾轮补充：L2 同构修复与下架同步（M3 执行）

### 6.1 `MostL2` override 绕过（原残余风险 1 已关闭）

`MostL2.onReceiveRequestThresholdMet` 覆写基类逻辑，因此基类的登记守卫对其无效。补丁在 override 内补同一行检查，并在 `initialize` 中登记 `bAzeroAddress`：

```solidity
// MostL2.initialize
if (_bAzeroAddress != address(0)) { supportedDestTokens[_bAzeroAddress] = true; }

// MostL2.onReceiveRequestThresholdMet
if (!_isSupportedDestToken(_destTokenAddress)) revert UnsupportedDestToken();
```

双轨结果：

| 用例 | 基线 | 修复态 |
|---|---|---|
| `_poc_/T3b_mostl2_unregistered_token` | **通过**（未登记代币经 L2 被铸造 1000 单位） | 通过（断言 revert） |
| `_holds_/T3b_mostl2_registry` | **失败** | **通过**（未登记被拒；bazero 正常铸造） |

既有 `MostL2.js` 的 `receiveRequest` 用例全部走原生标记 `bytes32(0)`，因此不受影响（见回归报告 C 套件仍为 62 通过）。

### 6.2 `removePair` 状态同步（原残余风险 2 已关闭）

```solidity
function removePair(bytes32 from) external onlyOwner whenPaused {
    delete supportedPairs[from];
    address token = bytes32ToAddress(from);
    isLocalToken[token] = false;
    supportedDestTokens[token] = false;
    emit PairRemoved(from);
}
```

双轨结果：

| 用例 | 基线 | 修复态 |
|---|---|---|
| `_holds_/T4_removePair_sync` | **失败** — `expected true to equal false`（下架后 `isLocalToken` 仍为 true） | **通过** |

该缺陷的实际影响：下架后该代币仍可按"本地代币"语义被入站请求释放，属**状态一致性缺陷（Low）**，与 V-03 同源，作为其关联项记录，不单列定级。
