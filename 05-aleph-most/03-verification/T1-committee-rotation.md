# T1 验证记录 — 委员会轮换后旧成员仍保有放行权

- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`
- 用例：`test/_poc_/eth/T1_old_committee_still_valid.js`、`test/_holds_/eth/T1_old_committee_revoked.js`、`src_fixed/eth/test/CommitteeRotation.fixed.test.js`
- 结论：**CONFIRMED（Critical）**
- 补丁：`src_fixed/patches/01-committee-and-dest-token.patch`（与 T3 合并为一个补丁）

---

## 1. 漏洞逻辑

`AbstractMost` 的委员会存储是**只增不减**的：

```
committee[keccak256(abi.encodePacked(committeeId, member))] = true   // AbstractMost.sol:130-137
```

`setCommittee` 只是把 `committeeId` 自增后再调用一次 `_setCommittee`（`367-374`），没有任何清理动作。而 `receiveRequest` 的准入判定完全基于**调用方传入的** `_committeeId`：

```
modifier _onlyCommitteeMember(uint256 _committeeId) { if (!isInCommittee(_committeeId, msg.sender)) revert NotInCommittee(); }   // 71-74
...
if (request.signatureCount >= signatureThreshold[_committeeId]) { onReceiveRequestThresholdMet(...); }                            // 333
```

由于请求哈希包含 `committeeId`，且 `requestNonce` 由调用方自由给定（`301`、`310-318`），离任成员可以：

1. 自选一个从未用过的 `requestNonce`；
2. 以历史 `committeeId` 构造全新请求；
3. 自行满足旧阈值（旧配置阈值常为 1）；
4. 触发 `onReceiveRequestThresholdMet` 的铸造/释放分支（`248-288`）。

**触发前提**：仅需持有一把曾经属于某届委员会的地址私钥。**不需要**当前委员会配合，也不需要桥处于异常状态。

**对照证据**：ink! 侧 `set_committee` 执行 `self.committees = committee_set;`（`azero/contracts/most/lib.rs:1169-1174`），把映射整体替换，旧 id 的成员资格被真正清除。两条链语义相反，说明 EVM 侧是遗漏而非有意设计。

---

## 2. 双轨结果

| 用例 | 基线 | 修复态 | 说明 |
|---|---|---|---|
| `_poc_/T1_old_committee_still_valid` | **通过**（攻击成立：离任成员铸造 1000 wAZERO） | 通过（`EXPECT_FIXED=1` 下断言 revert，攻击被拦） | 攻击路径可复现 |
| `_holds_/T1_old_committee_revoked` | **失败** — `AssertionError: Expected transaction to be reverted` | **通过** | 不变量被打破 |
| `src_fixed/.../CommitteeRotation.fixed.test.js`（修正后的官方用例） | **失败** | **通过**（旧成员 revert，新成员放行并铸造成功） | 业务路径未受影响 |

关键观测（基线）：
```
[POC] T1 旧委员会放行权
  √ 轮换到新委员会后，离任成员仍能完成一笔铸造
```
断言内容：`processedRequests[hash] == true`、`wrapped.balanceOf(guardianA) == AMOUNT`。

---

## 3. 补丁

`src_fixed/eth/contracts/AbstractMost.sol`：

```solidity
error CommitteeNotCurrent();

) external whenNotPaused _onlyCommitteeMember(_committeeId) {
    // 只允许"当前"委员会推进请求：轮换后历史 committeeId 一律失效
    if (_committeeId != committeeId) revert CommitteeNotCurrent();
```

设计取舍：
- 采用"进入即拒绝"而非"轮换时清空"，因为清空需要遍历旧集合（链上不可行），且会与 `processedRequests` 历史语义冲突。
- 新错误类型便于链下监控区分"非法调用"与"普通重放"。
- 存储布局不变（未新增状态变量），对已部署代理合约可平滑升级。

---

## 4. 残余风险

1. **旧请求的清算**：若轮换前已有 `pendingRequests` 收集部分签名，轮换后这些请求将永久无法完成（本补丁使其失效）。需在轮换流程中增加"轮换前清理或作废在途请求"的运维步骤。
2. **ink! 侧无此问题**，但 L2 `most-l2` 未做独立复核 → 列入 M4 复查项。
3. 仓库自带用例 `eth/test/Most.js:509 "Committee rotation"` 断言的是"离任成员仍可投票"，**把缺陷写成了期望**。M4 应替换为 `src_fixed/eth/test/CommitteeRotation.fixed.test.js` 的语义。

---

## 5. 影响评估

| 维度 | 评估 |
|---|---|
| 受影响资产 | 桥控铸币权的全部 wrapped 资产；桥合约内锁定的本地代币与原生币 |
| 上限 | 无上限（每笔请求可自选金额与 nonce） |
| 前置条件 | 持有任一历史委员会成员私钥 |
| 可检测性 | 链上可检测（旧 `committeeId` 出现在 `RequestProcessed` 事件中），但当前无监控规则 |
| 定级 | **Critical** |
