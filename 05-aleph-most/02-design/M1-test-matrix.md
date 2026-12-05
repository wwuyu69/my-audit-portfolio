# M1 双轨测试矩阵 — `05-aleph-most`

- 基线：`9eef7cfd…`
- 覆盖对象：`stride-threat-model.md` 的 S1–S9
- 本文件只**规划**，不含任何脚本（脚本在 M2 落盘）

---

## 1. 双轨定义

| 轨道 | 落点 | 回答的问题 | 判定"通过"的含义 |
|---|---|---|---|
| `_poc_` | `test/_poc_/` | 该攻击**能否成立**？ | 攻击成立 ⇒ 该攻击面被证实，进入 M4 修复 |
| `_holds_` | `test/_holds_/` | 该**状态不变量是否被守住**？ | 不变量被打破 ⇒ 同一条攻击面的另一种证明；不变量成立 ⇒ 该维度当前无问题，登记为回归基线 |

两轨必须针对**同一组参数**互为对照：`_poc_` 走恶意路径，`_holds_` 走正常路径并在同一点断言不变量，从而区分"设计如此"与"实现失误"。

**环境约定**

- EVM 侧：Hardhat（`eth/`，Node 20.6.0，本地 Hardhat Network）；PoC 目录 `test/_poc_/eth/`，不写入 `eth/test/`。
- ink! 侧：`drink!` 测试栈（`azero/contracts/drink-tests/` 的既有运行时），PoC 目录 `test/_poc_/azero/`。
- 链下：`cargo test`（relayer crate 单测 + 状态机模拟），PoC 目录 `test/_poc_/relayer/`。
- 所有 PoC 只允许操作本地链/本地进程，禁止指向任何真实网络端点（占位符 `RPC_URL`）。

---

## 2. 矩阵总表

| ID | 攻击面 | `_poc_` 目标 | `_poc_` 判据（可观测证据） | `_holds_` 不变量 | `_holds_` 断言形态 | 优先 | 依赖 |
|---|---|---|---|---|---|---|---|
| **T1** | S1 旧委员会永久有效 | 部署 `Most`（A=1人/th=1）→ `pause` → `setCommittee(B)` → `unpause` → A 调用 `receiveRequest` 完成新请求 | `WrappedToken.balanceOf(A)` 增加；`processedRequests[hash]==true`；`RequestProcessed` 事件 | 只有 `committeeId == 当前 committeeId` 的成员可推进请求 | 遍历历史 committeeId ∈ [0, 当前)，断言 `receiveRequest` revert `NotInCommittee` | P0 | Hardhat |
| **T2** | S2 单密钥阈值 | 用单把 dev 密钥完成"EVM→AZERO 请求 + 目标链放行 + 反向请求"全链 | 双向资产变动成立；无第二签名参与 | 生产类配置必须满足 `members >= 3 && threshold >= 2` | 解析 4 套 hardhat `deploymentConfig` 与 4 份 `azero/env/*.json`，逐项断言 | P0 | 配置文件解析（无需启动链） |
| **T3** | S3 入站无域约束 | 合法委员会对 `destToken ∉ supportedPairs` 的地址发起 `receiveRequest`（mint 分支） | 目标代币被铸造；无 revert | 已 `processed` 的请求，其 `destToken` 必须 ∈ 当时 `supportedPairs` | 记录每次 `processedRequests` 写入时的 `(hash, destToken, pairsSnapshot)` 并断言 | P0 | Hardhat / drink |
| **T4** | S3 次级：`removePair` 不清 `isLocalToken` | `addPair(t,true)` → `removePair(t)` → 观察 `isLocalToken[t]` 仍为 true 时可走释放分支 | 下架后仍能完成该代币的入站请求 | `isLocalToken[t] == true ⟹ t 在当前 supportedPairs 中且 isLocal 语义有效` | 逐对 `addPair/removePair` 后断言两表一致 | P1 | Hardhat / drink |
| **T5** | S4 signer 无认证 | 本机起 `signer`，用独立客户端连 vsock 发起 `SignEthTx(chain_id=B)` | 返回签名可在 B 链上恢复出守护者地址 | signer 只响应白名单对端；`chain_id` 必须等于本地配置 | 断言非白名单连接被拒；断言 `chain_id != 本地配置` 时拒绝签名 | P0 | signer 进程 + 本地 vsock |
| **T6** | S5 消息丢失 | 模拟 azero→eth 单事件 revert，观察 batch 是否仍 ack 并封块 | Redis 游标前进；该 `request_hash` 之后不再被处理 | "每个源链事件最终 processed 或存在于显式失败表" | 事件状态机模型：`emitted → seen → submitted → confirmed/failed(记录)`，断言无中间态丢失 | P1 | relayer 单测 + 模拟 RPC |
| **T7** | S5 重复处理 / nonce 竞态 | 并发触发 azero→eth 提交，观察 nonce 复用与重复投票 | 出现同 nonce 两笔 / 区间被重复处理 | `nonce` 严格单调且无复用；`processed(block)` 单调 | 记录每次 `sign_call` 的 nonce，断言唯一且递增 | P1 | relayer 单测 |
| **T8** | S6 管理权单点 | 逐函数验证"非 owner 必 revert、owner 成功"；并检查是否发事件 | 权限矩阵表；`set_code`/`recover_*`/`setFlatFee` 无事件 | 高危管理动作必须处于 halted 且发事件 | 断言 `set_code`/`recover_*`/`setFlatFee` 在未 halt 时应 revert（当前预期失败 → 记为设计缺口） | P1 | Hardhat / drink |
| **T9** | S7 限额语义 | 极小额与极大额各发一笔 | 极小额 revert `LimitExceeded`；极大额放行 | `isRequestAllowed` 应存在上限语义 | 断言 `amount` 超过 `cap` 时 revert（当前无 cap → 预期断言失败） | P1 | Hardhat |
| **T10** | S7 限额 fail-open | 让 `TransferLimit` 调用 revert（如价格源异常），再发请求 | 请求成功（限额失效） | 限额合约异常时必须 fail-closed 或显式事件 | 断言异常路径下发出 `LimitBypassed` 类事件（当前无 → 预期失败） | P1 | Hardhat |
| **T11** | S7 费率边界 | 构造极端 `min_gas_price/max_gas_price/base_fee_buffer`，调 `get_base_fee` | 是否回绕/返回越界值 | `get_base_fee ∈ [min·relay, max·relay·(1+buffer)]` | 属性测试（随机参数域）断言区间 | P1 | drink |
| **T12** | S8 原生路径语义 | `MostL2` 环境让 `swap_from_bazero` 失败（池子 revert），观察收款人所得 | 收款人收到 bazero 而非原生币；`SwapFailed` 事件 | "原生桥接请求，收款人最终持有的资产种类与金额符合请求语义" | 断言收款人原生余额增加量 == 请求金额（预期失败） | P1 | Hardhat |
| **T13** | S8 小额滑点 | `sendRequestNative` 且 `amount_to_bridge` 使 `(amount/100)*99 == 0` | 零滑点下限，交易被接受 | `min_amount_out > 0` 且与金额单调 | 参数化断言 `min_amount_out` 单调性与下界 | P2 | Hardhat |
| **T14** | S8 供给守恒 | 多轮双向桥接后对账 | —（PoC 侧只负责产生流量） | `wrapped 总供应 <= 源链锁定量`；`AZERO 余额 >= pocket money + wAZERO 抵押 + 在途负债` | 快照账本 + 全流程后对账断言 | P0 | Hardhat + drink 联合 |
| **T15** | S9 敏感面 | 用 `grep`-式断言扫描构建产物与日志输出 | 生产构建中出现 dev 助记词/私钥 hex 即命中 | 生产构建与 `info!` 日志不得含 32 字节 hex 或 dev 助记词 | 字符串扫描断言（对 `00-m0/evidence` 同款规则） | P1 | 静态扫描 |

---

## 3. 按被测组件的覆盖分配

| 组件 | 相关用例 | 现有自带测试 | 缺口 |
|---|---|---|---|
| `AbstractMost` / `Most` | T1, T3, T4, T8, T9, T10 | `eth/test/Most.js`（26 KB）、`TransferLimit.js` | 无"委员会轮换后旧成员"用例；无限额 fail-open 用例 |
| `MostL2` | T3, T8, T12, T13, T14 | `eth/test/MostL2.js`（15.7 KB） | 无 swap 失败路径的资产种类断言；无小额滑点用例 |
| ink! `most` | T3, T4, T8, T11, T14 | `azero/contracts/drink-tests/src/tests.rs`（20 KB）、`azero/contracts/tests/lib.rs` | 无入站 `destToken ∉ pairs` 用例；无费率溢出属性测试 |
| ink! `most-l2` | T3, T8, T14 | 同上 | 无 `add_pair` 无校验的后果断言 |
| relayer | T5, T6, T7 | `relayer/` 无集成测试（仅 `signer_tester` 手工工具） | 消息丢失/重复/游标语义全部空缺 |
| 配置面 | T2, T15 | 无 | 全部新增 |

---

## 4. 执行顺序与依赖

```mermaid
graph TD
    A[T2 配置断言<br/>无依赖，纯解析] --> B[T1 旧委员会]
    A --> C[T3 入站域约束]
    B --> D[T14 供给守恒<br/>需要 T1/T3 的流量]
    C --> D
    D --> E[T12/T13 原生路径]
    A --> F[T5 signer 无认证]
    F --> G[T6/T7 消息丢失与 nonce]
    E --> H[M3 汇总验证报告]
    G --> H
    B --> H
    C --> H
```

- **P0（先做，可独立结论）**：T1、T2、T3、T5、T14 —— 覆盖"授权缺口"与"单点信任"两条主线。
- **P1**：T4、T6、T7、T8、T9、T10、T11、T12、T15。
- **P2**：T13。

---

## 5. 判定与登记规则

1. `_poc_` 成立 ⇒ 记 `CONFIRMED`，附最小复现步骤、受影响的合约/函数、影响资产种类与上限。
2. `_poc_` 不成立但 `_holds_` 断言失败 ⇒ 记 `INVARIANT-BROKEN`，同样按缺陷登记。
3. 两轨均通过（攻击不成立且不变量成立）⇒ 记 `MITIGATED`，写入回归基线，M4 复测必须复跑。
4. 无法在本地复现的项 ⇒ 记 `UNVERIFIED`，禁止写入最终报告的"漏洞"章节，只能进"残余风险"。

## 6. 与自证要求的关系

每个用例必须留下：输入参数快照、执行日志、断言输出、以及对应的基线 commit 前缀。任何无法挂到 `9eef7cfd…` 的结果视为无效。
