# M2 最终报告：双轨验证与修复

| 项 | 内容 |
| --- | --- |
| 项目 | RSK ↔ ETH Token Bridge 合约层（`04-rsk-tokenbridge`） |
| 基线 | `29f0ac0f93a9bb49e90d7cebae614e1236864fec`（`master`，`v3.0.1-Pre-25-g29f0ac0`） |
| 阶段 | M2（双轨测试与漏洞验证） |
| 口径 | 默认拒绝（Deny by Default）：凡未把操作主体与对象显式绑定到原始声明的授权，一律视为越权 |
| 结论 | 高危 2 项、中危 1 项（含子项），全部完成确定性复现与修复回归 |
| 测试 | 基线态 18/18 通过；修复态 18/18 通过（同一套用例，按 `AUDIT_FIXED` 切换断言方向） |
| 交付 | 6 个 PoC、3 组不变式、3 份发现记录、3 类补丁、合并修复副本 |

## 1. 发现汇总

| 编号 | 标题 | 严重度 | 置信度 | 位置 | 修复 |
| --- | --- | --- | --- | --- | --- |
| F-001 | 领取归属可被发送方单方面改写（`claimFallback` 重定向）+ 零地址入金永久停滞 | **高** | 确认 | `Bridge.sol:309-318`、`:569-577` | 已修复 |
| F-002 | 验证者投票未绑定链上下文（旧票跨链复用；记账不可逆顶替） | **高** | 确认 | `Federation.sol:108-137`、`Bridge.sol:193` | 子项 A 已修复；子项 B 建议运营层兜底 |
| F-003 | 精度换算与手续费取整导致价值侵蚀（全额抽成；余数丢弃） | **高 / 中** | 确认 | `Bridge.sol:594-600`、`:497-501` | 已修复 |

## 2. 范围与方法

- **范围**：`bridge/contracts/**` 中的业务实现（84 个 Solidity 文件），重点为 `Bridge`、`Federation`、`AllowTokens`、`SideToken` 与代理/多签的权限接线。
- **方法**：静态测绘（M1）→ 攻击面排序 → 双轨用例（`_poc_` 证明违反态、`_holds_` 固定不变式）→ 修复 → 双态回归。
- **口径**：不复用项目自带测试的断言结论；`bridge/flatten`、`bridge/deployments/solcInputs`、`bridge/slither.db.json` 全程未作为事实源。

## 3. 环境与编译基线

| 项 | 结果 |
| --- | --- |
| 运行时 | Node 16.20.2（对齐仓内 `engines.node=16` / `.nvmrc=16.14`） |
| 构建 | hardhat 2.9.3（按锁文件钉定）、`solc 0.8.9+commit.e5eed63a`、`evm=istanbul`、optimizer 200 |
| 依赖位置 | `_audit_cache/hh/node_modules`；被审目录 `bridge/` 零写入 |
| 首次编译 | 84 个文件、87 个产物 |
| ABI 一致性 | 与仓库已提交 `bridge/abi/*.json` 的 17 项全部一致，0 差异 |
| 编译器确定性 | hardhat 2.30.0 与 2.9.3 产出的 17 个关键合约字节码逐字节相同 |
| 环境问题 | ① 上游锁文件 `colors`/`axios` 的 `version` 写成区间，npm 8 无法解析；② 内置编译器下载被环境拦截；③ Node 16 缺 `ReadableStream`/`Blob`/`File` 全局对象；④ `@trufflesuite/chromafi` 拖入的 cheerio 1.2 要求 Node 20+。处置：按锁钉版本、手工预置并校验编译器、运行期兼容层、钉 `cheerio@1.0.0-rc.12` |

## 4. F-001 领取归属（高危）

**逻辑**：`claimFallback` 以「调用者等于记账 sender」为唯一条件，却把赔付对象硬编码为 `_msgSender()`，入参 `_claimData.to` 被忽略。发送方由此获得「把已记账额度领给自己」的能力，而收款人在额度被消耗后再领取只会得到 `Already claimed`。

**路径**：入金声明收款人为 V → 联邦者记账 → 发送方抢先 `claimFallback` → V 分文未得，发送方在目的链收回本金，等价于可单方面撤销的支付。

**证据**：`P01` 显示 `Claimed._reciever` 等于发送方、发送方余额回到 `1000e18`、收款人为 0、桥被放空，收款人后续 `claim` 回滚 `Already claimed`。附带子项 `P02`：`to = 0` 的入金照常锁仓并发出 `Cross`，但记账被 `Bridge: Null To` 拒绝，任何领取路径都不存在，`100e18` 永久滞留。

**修复**：赔付对象改回 `_claimData.to`（发送方仅保留代触发权限）；入金侧补 `require(to != NULL_ADDRESS)`，与出金侧对称。

## 5. F-002 投票未绑定链上下文（高危）

**子项 A（阈值绕过）**：`validateTransaction` 兼容「多链键」与「旧版 7 字段键」两套票记录，而旧键不含任何链 ID。升级后，旧票在语义上是链无关授权，可被任意链对上下文消耗。`P03` 在 5 成员、`required=2`（有效阈值 3）的配置下，用 2 张旧票 + 1 张新票完成记账，收款人随即成功领取 `1000e18` —— **真实投票数 1，阈值 3**。

**子项 B（不可逆顶替）**：`Bridge.acceptTransfer` 以 `transactionHash` 单键绑定，一次错误参数的接受会永久占用该键，正确参数的领取再也无法通过哈希校验（`P04`：`Wrong transactionDataHash`）。该项不提供代码补丁——放宽键会重新打开双花面，应由治理与链下告警兜底。

**修复**：计票与投票去重均只认多链键；`isProcessed` 保留旧键判断，防止历史已执行交易被重放。升级公告需说明：只投过旧票、未达阈值的交易需成员按新键重新投票。

## 6. F-003 精度与手续费取整（高 / 中）

**子项 A（全额抽成）**：回铸分支把「净额对 granularity 的余数」并入手续费。当净额小于一个精度单位时，本金被整体吸收：`P05` 中 `1e10` 归链产生 `Cross._amount = 0`、手续费地址独得 `1e10`（100%），而配置层费率上限为 10%。

**子项 B（余数丢弃）**：出金路径 `_amount.div(10**(18-decimals))` 向下取整且 `claimed` 置真：`P06` 中记账值 `10000000007`、实收 `1`、丢弃 `7`，不可重试。

**修复**：回铸分支要求净额 ≥ 一个精度单位；出金要求记账值对齐代币精度。两者均为前置校验，正常金额行为不变（`I5` 对照组修复前后均通过）。

## 7. 修复合并与回归

合并副本：`src_fixed/merged/Bridge.sol`（F-001 + F-003）、`src_fixed/merged/Federation.sol`（F-002）。

| 合约 | 基线 deployed | 修复 deployed | 说明 |
| --- | --- | --- | --- |
| `Bridge` | 20,109B `25d8bc3e…` | 20,400B `03b7d9e3…` | 三处校验 |
| `Federation` | 7,999B `f89ec2e2…` | 7,857B `4cbf21e0…` | 计票键收窄（未用形参保留以维持签名） |

回归矩阵（同一套 9 个用例文件）：

| 模式 | 命令环境 | 结果 |
| --- | --- | --- |
| 基线态 | `AUDIT_FIXED` 未设置，指向原始合约产物 | **18 passing / 0 failing** |
| 修复态 | `AUDIT_FIXED=1`，指向合并副本产物 | **18 passing / 0 failing** |

断言方向随模式切换：缺陷探测器在基线态断言「缺陷存在」，在修复态断言「攻击被阻、资产不受损」，因此两态同时全绿即代表「复现成立 + 修复有效 + 无回归」。

## 8. 残余风险与建议

| 编号 | 风险 | 建议 |
| --- | --- | --- |
| R1 | 部署脚本部署 2 参 `SideTokenFactoryV1`，而 `Bridge` 调用 3 参版本，按脚本从头部署时侧链代币创建会失败 | 核对生产实际使用的工厂实现，统一脚本与实现 |
| R2 | `AllowTokens.getConfirmations()` 在全合约层无调用者，确认深度纯靠链下自律 | 若要链上强制，需在 `acceptTransfer` 侧引入轻客户端或最小确认数校验 |
| R3 | 出金路径无链上限额，暂停也不阻断 `claim` | 明确应急响应预案；如需链上刹车，应引入出金限额 |
| R4 | 升级权与资金权收敛到同一多签，且无时间锁 | 引入升级延迟与多方复核；对 `ProxyAdmin.owner` 做定期核对 |
| R5 | `claimFallback` 若确为业务所需，重定向能力仍存在 | 加时间锁 + 区分性事件 `ClaimedViaFallback` |
| R6 | 小额归链在修复后被直接拒绝 | 若需支持粉尘归链，需另行设计余数归属方案 |

## 9. 附录

### 9.1 用例清单

| 轨道 | 文件 | 覆盖 |
| --- | --- | --- |
| `_poc_` | `P01_claim_fallback_redirect.js` | F-001 主体（改领） |
| `_poc_` | `P02_zero_receiver_lock.js` | F-001 子项（零地址停滞） |
| `_poc_` | `P03_legacy_vote_reuse.js` | F-002 子项 A（阈值绕过） |
| `_poc_` | `P04_accept_takeover.js` | F-002 子项 B（不可逆顶替） |
| `_poc_` | `P05_fee_rounding_dust.js` | F-003 子项 A（全额抽成） |
| `_poc_` | `P06_claim_truncation.js` | F-003 子项 B（余数丢弃） |
| `_holds_` | `I2_threshold_binding.js` | 阈值绑定（H1/H2 探测器/H3 对照） |
| `_holds_` | `I5_fee_accounting.js` | 费率与精度会计（H1 对照/H2 探测器） |
| `_holds_` | `I7_claim_attribution.js` | 领取归属与守恒（H1/H2/H3/H4 探测器） |

### 9.2 运行命令

```powershell
$d = 'E:\node-v16.20.2-win-x64\node-v16.20.2-win-x64'
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
$env:PATH = "$d;$env:PATH"
Set-Location "$root\_audit_cache\hh"
$files = @(
  "$root\test\_poc_\P01_claim_fallback_redirect.js",
  "$root\test\_poc_\P02_zero_receiver_lock.js",
  "$root\test\_poc_\P03_legacy_vote_reuse.js",
  "$root\test\_poc_\P04_accept_takeover.js",
  "$root\test\_poc_\P05_fee_rounding_dust.js",
  "$root\test\_poc_\P06_claim_truncation.js",
  "$root\test\_holds_\I2_threshold_binding.js",
  "$root\test\_holds_\I5_fee_accounting.js",
  "$root\test\_holds_\I7_claim_attribution.js"
)
# 基线态
& "$d\node.exe" -r ".\scripts\polyfill.js" ".\node_modules\hardhat\internal\cli\cli.js" test @files --config hardhat.config.js
# 修复态（在合并副本目录）
$env:AUDIT_FIXED = '1'
Set-Location "$root\_audit_cache\hh\verify-fix"
& "$d\node.exe" -r "..\scripts\polyfill.js" "..\node_modules\hardhat\internal\cli\cli.js" test @files --config hardhat.config.js
```

### 9.3 日志

| 文件 | 内容 |
| --- | --- |
| `20-m3/_poc/F-001-run.log` | F-001 双轨首轮通过记录 |
| `20-m3/_poc/F-002-F-003-baseline.log` | 基线态全量（18 passing） |
| `20-m3/_poc/F-002-F-003-fixed.log` | 修复态全量（18 passing） |
| `20-m3/_poc/F-001-compile-baseline.txt` | 编译基线与 ABI 比对 |

### 9.4 合规声明

1. 被审目录 `bridge/` 全程零写入：`git status` 为空、HEAD 未变、锁文件哈希未变。
2. 全部资产地址、密钥、端点均以占位符表示，报告与脚本中不含真实凭据。
3. 文档与用例注释均为审计员第一人称表述，无机器痕迹类词汇。
4. 修复代码只存在于 `src_fixed/`，未回写被审目录。

---

审计员 · 2026-12-05
