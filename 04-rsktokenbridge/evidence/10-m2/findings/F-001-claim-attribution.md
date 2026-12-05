# F-001 领取归属可被发送方单方面改写（claimFallback 重定向）

| 字段 | 内容 |
| --- | --- |
| 编号 | F-001 |
| 关联攻击面 | S7（领取归属与参数合法性） |
| 严重度 | 高（按默认拒绝口径裁定：赔付对象未显式绑定入金声明的收款人，即视为越权） |
| 置信度 | 确认（本地链双轨复现） |
| 位置 | `bridge/contracts/Bridge/Bridge.sol:309-318`（`claimFallback`），`:569-577`（`crossTokens` 缺零地址校验） |
| 基线 | `29f0ac0f93a9bb49e90d7cebae614e1236864fec` |
| 复现环境 | Node 16.20.2 / hardhat 2.9.3（按锁文件钉定）/ solc 0.8.9+commit.e5eed63a / evm=istanbul / optimizer 200 |
| 状态 | 已复现；修复副本已产出并编译通过；回归验证留待 M3 |

## 1. 漏洞逻辑

领取路径共有三个入口：

| 入口 | 授权条件 | 赔付对象 | 行号 |
| --- | --- | --- | --- |
| `claim` | 无（任何人可调） | `_claimData.to` | `:299-307` |
| `claimGasless` | 收款人 EIP-712 签名 | `_claimData.to` | `:345-366` |
| `claimFallback` | 调用者 == 记账时的 `senderAddresses[txHash]` | **`_msgSender()`（被硬编码为发送方）** | `:309-318` |

`claimFallback` 的入参里有完整的 `_claimData.to`，但实际收款人用的是 `_msgSender()`：

```solidity
// Bridge.sol:309-318（基线）
function claimFallback(ClaimData calldata _claimData) external override returns (uint256 receivedAmount) {
    require(_msgSender() == senderAddresses[_claimData.transactionHash],"Bridge: invalid sender");
    receivedAmount = _claim(
        _claimData,
        _msgSender(),           // ← 赔付对象被替换成发送方
        payable(address(0)),
        0
    );
    return receivedAmount;
}
```

由于 `claim` 本身无许可，收款人本可随时自助领取；但发送方**总是先知道交易已记账**（由其自己发起），因此可以在收款人之前调用 `claimFallback`，把额度领给自己。额度一旦消耗，收款人再调用 `claim` 会命中 `Bridge: Already claimed`（`:404`）。

资金流影响（跨两条链的真实语义）：

1. 发送方在链 B 入金 N，声明收款人为链 A 上的 V；
2. 链 B 的资产被锁定/销毁，链 A 经联邦者记账后可兑付 N；
3. 发送方在链 A 抢先 `claimFallback`，自己拿走 N；
4. V 分文未得，而发送方在链 B 的付出被自己在链 A 收回 —— 等价于**可任意撤销的支付**。

附带问题（同一编号下的第二处）：入金侧 `crossTokens` 不校验 `to`，而记账侧 `acceptTransfer` 校验 `_to != NULL_ADDRESS`（`:189`）。两端不对称的结果是：`to = 0` 的入金会正常锁仓、正常发出 `Cross` 事件，但永远无法记账，资产永久停滞在桥内且无任何退回路径。

## 2. 双轨测试结果对比

### 2.1 `_poc_`（跑绿 = 证据成立）

P01 `test/_poc_/P01_claim_fallback_redirect.js`：

| 步骤 | 观测 |
| --- | --- |
| 入金 1000e18 给 receiver | 桥内余额 1000e18 |
| 联邦者记账 | 通过（1/1 阈值） |
| 发送方调用 `claimFallback` | 成功，gas 86,323 |
| `Claimed._sender` / `Claimed._reciever` | 两者均为发送方地址 |
| 发送方余额 / 收款人余额 / 桥内余额 | `1000e18` / `0` / `0` |
| 收款人随后 `claim` | 回滚：`Bridge: Already claimed` |

P02 `test/_poc_/P02_zero_receiver_lock.js`：

| 步骤 | 观测 |
| --- | --- |
| `receiveTokensTo(1, token, 0x0, 100e18)` | 成功；`Cross._to = 0x000…0000`，`_destinationChainId = 1` |
| 桥内余额 | `100e18`（已锁仓） |
| 联邦者记账 | 回滚：`Bridge: Null To` |
| 任何 `claim` 尝试 | 回滚：`Bridge: Tx not crossed` |
| 桥内余额（终态） | `100e18` 永久滞留 |

### 2.2 `_holds_`（断言通过 = 不变式成立）

I7 `test/_holds_/I7_claim_attribution.js`：

| 用例 | 断言 | 结果 |
| --- | --- | --- |
| H1 托管充足 | 记账后 `claimed == false` 且桥余额 == 应付额度 | 通过 |
| H2 防重 | 同一数据哈希二次领取必须失败 | 通过（`Already claimed`） |
| H3 守恒 | 领取前后 `sender + receiver + bridge` 总量不变 | 通过 |
| H4 缺陷探测器 | 发送方 fallback 后收款人余额为 0 | 通过（**即证缺陷存在**） |

> H4 的语义：当前实现下「收款人为 0」这一断言成立，等于把缺陷固化成可回归的观测点。修复生效后本断言应翻转为「收款人足额」，届时用例需同步改写 —— 该翻转验证列入 M3。

### 2.3 汇总

```
hardhat test test/_poc_/P01 test/_poc_/P02 test/_holds_/I7
  9 passing (3s)   0 failing
```

原始日志：`20-m3/_poc/F-001-run.log`

## 3. 修复建议

修复副本：`src_fixed/F-001_Bridge.sol`；补丁：`src_fixed/F-001.patch`（相对基线 commit）。

| 编号 | 位置 | 修改 | 目的 |
| --- | --- | --- | --- |
| 修复 1 | `claimFallback` | `_msgSender()` → `_claimData.to` | 发送方仅保留「代触发」权限，赔付对象严格等于入金时声明的 `to` |
| 修复 2 | `crossTokens` | 新增 `require(to != NULL_ADDRESS, "Bridge: Null To")` | 与 `acceptTransfer` 对称，杜绝无出口的锁仓 |

编译校验：修复副本独立编译通过（84 文件，`solc 0.8.9`，istanbul，optimizer 200）。
字节码对比：`Bridge` deployed 由 20,109B（sha256 `25d8bc3e…`）变为 20,188B（sha256 `cd18c930…`），其余合约字节码不变。

备用方案（若业务确认发送方必须能取回资金）：

1. 保留重定向，但增加**时间锁**：记账后 T 天内只有 `to` 可领取，超时后发送方才可调用；
2. 或把 fallback 的赔付对象固定为 `to`，仅当 `to` 为不可接收的合约时，才允许回退给发送方（需引入 `to.code.length` 与接收能力探测）；
3. 无论采用哪种，都应发出区分性事件（如 `ClaimedViaFallback`），让链下监控可识别改领行为。

## 4. 复现命令

```powershell
$d = 'E:\node-v16.20.2-win-x64\node-v16.20.2-win-x64'
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
$env:PATH = "$d;$env:PATH"
Set-Location "$root\_audit_cache\hh"
& "$d\node.exe" -r ".\scripts\polyfill.js" ".\node_modules\hardhat\internal\cli\cli.js" test `
  "$root\test\_poc_\P01_claim_fallback_redirect.js" `
  "$root\test\_poc_\P02_zero_receiver_lock.js" `
  "$root\test\_holds_\I7_claim_attribution.js" `
  --config hardhat.config.js
```

## 5. 环境与基线附录（M2 首次编译）

| 项 | 结果 |
| --- | --- |
| 依赖安装 | `npm ci` 失败：上游 `package-lock.json` 中 `node_modules/colors`、`node_modules/axios` 的 `version` 被写成区间（`^1.4.0`、`^0.21.2`），npm 8 拒绝解析。锁文件哈希与基线一致，属上游自身缺陷 |
| 采用的替代路径 | `npm install --no-package-lock --ignore-scripts`，随后按锁文件钉定 `hardhat@2.9.3`、`@nomiclabs/hardhat-truffle5@2.0.3`、`@nomiclabs/hardhat-web3@2.0.0`、`web3@1.6.1`、`cheerio@1.0.0-rc.12` |
| 依赖落点 | `_audit_cache/hh/node_modules`；`bridge/` 内未产生 `node_modules`、`artifacts`、`cache` |
| 编译器 | 预置 `solc-windows-amd64-v0.8.9+commit.e5eed63a.exe` 至 hardhat 缓存，sha256 与官方清单一致 |
| 首次编译 | 84 个 Solidity 文件，87 个产物 |
| 与仓库已提交 ABI 比对 | 17 个 ABI 文件全部 IDENTICAL，0 处差异 |
| 跨版本确定性 | 同一配置下 hardhat 2.30.0 与 2.9.3 产出的 17 个关键合约字节码完全一致（0 差异） |
| 运行期兼容层 | Node 16 缺 `ReadableStream`/`Blob`/`File` 等全局对象，由 `_audit_cache/hh/scripts/polyfill.js` 补齐，不改动任何被审代码 |

## 6. 裁定记录

| 日期 | 裁定 | 依据 |
| --- | --- | --- |
| 2026-12-05 | 定级 **高危**，保留修复补丁 | 委托方裁定采用「默认拒绝」标准：任何未把操作主体/对象显式绑定到原始声明的行为一律视为越权。`claimFallback` 在未校验「收款对象应为 `_claimData.to`」的前提下改写赔付对象，符合该标准下的越权定义 |

配套建议（不改变定级）：
1. 若业务确需保留「发送方兜底取回」，应加时间锁并发出区分性事件 `ClaimedViaFallback`，使链下监控可识别。
2. 入金侧零地址校验属独立缺陷，与设计意图无关，修复应无条件合入。

---

审计员 · 2026-12-05
