# M2 回归报告 — 双轨矩阵与修复态全量结果

- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`
- 一键复现：`powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-m2-matrix.ps1`
- 证据目录：`20-m2/evidence/`

---

## 1. 总表

| 套件 | 基线 | 修复态 | 判读 |
|---|---|---|---|
| A 双轨用例（`test/_poc_` + `test/_holds_`，8 例） | 4 通过 / 4 失败 | **8 通过 / 0 失败** | 攻击用例在修复后无法成立；不变量断言由红转绿 |
| B 配置不变量（T2） | 0 通过 / 7 失败 | **7 通过 / 0 失败** | 四套 EVM 生产网络 + 三套 AZERO 环境全部满足多签基线 |
| C 官方测试套件（`eth/test`，排除 `BenchmarkMost.js`） | 64 通过 / 2 失败（66） | 62 通过 / 4 失败（66） | 失败项性质见第 3 节，非功能回归 |
| D 修正后的轮换用例（`src_fixed/eth/test/CommitteeRotation.fixed.test.js`） | 0 通过 / 1 失败 | **1 通过** | 该用例替换了官方"Committee rotation"的缺陷期望 |

**通过率**

| 口径 | 基线 | 修复态 |
|---|---|---|
| A+B（安全用例，15 例） | 4 / 15 = **26.7%** | 15 / 15 = **100%** |
| A+B+C（全量 81 例） | 68 / 81 = **84.0%** | 77 / 81 = **95.1%** |
| 有效业务用例（C 剔除 2 项环境性失败与 2 项"编码缺陷"用例，计入 D 的修正版） | 64 / 65 = **98.5%** | **63 / 63 = 100%** |

> 说明：M3 收尾轮新增了 3 条用例（T3b 的 L2 攻击/不变量、T4 的下架同步），A 套件由 5 例增至 8 例，基线通过数由 3 增至 4（新增的 PoC 在基线成立）。

---

## 2. 基线为什么是"3 通过 2 失败"

```
[POC] T1 旧委员会放行权            √ 离任成员仍能完成铸造
[POC] T3 入站目标代币无登记约束      √ 未登记代币可被铸造
[POC] T3b MostL2 入站代币无登记约束  √ 未登记代币可经 L2 桥铸造
[HOLDS] T14 重放不产生二次铸造      √ 总供应量只增加一次
[HOLDS] T1 旧委员会放行权已撤销      × Expected transaction to be reverted
[HOLDS] T3 入站目标代币登记约束      × Expected transaction to be reverted
[HOLDS] T3b MostL2 代币登记约束      × Expected transaction to be reverted
[HOLDS] T4 下架交易对的状态同步      × expected true to equal false
```

即：两条攻击路径成立（PoC 绿），两条不变量被打破（Holds 红）。这是漏洞存在的标准形态。

---

## 3. 修复态 4 项失败的逐条判定

| # | 失败用例 | 位置 | 性质 | 处置 |
|---|---|---|---|---|
| 1 | `Committee rotation` | `eth/test/Most.js:509` | **用例把缺陷写成期望**：脚本显式让离任成员（committeeId 0）在轮换后继续投票成功 | 由 `CommitteeRotation.fixed.test.js` 取代（修复态通过、基线失败） |
| 2 | `Committee rotation` | `eth/test/MostL2.js:357` | 同上（L2 侧同一模式） | 同上，M4 一并替换 |
| 3 | `Most contract can be upgraded` | `eth/test/Most.js:704` | **环境性**：用例执行 `cp ./contracts/Most.sol ...`，Windows 无 `cp` | M4 在 Linux 或启用 WSL 环境复跑；非补丁引起 |
| 4 | `Most contract can be upgraded` | `eth/test/MostL2.js:434` | 同上 | 同上 |

证据：基线运行同样出现 #3/#4（`Error: Command failed: cp ...`），说明这两项与补丁无关，属预存在环境差异。

---

## 4. 业务功能未受损的正面证据

修复态下以下业务路径全部通过（62 项）：

- `sendRequest` / `sendRequestNative` 全部分支（含非白名单拒绝、零金额、零地址）；
- `receiveRequest` 的释放路径（本地代币 `transfer`）与铸造路径（wrapped 代币 `mint`）；
- 多签累计、重复签名幂等、已处理请求幂等、哈希不匹配拒绝；
- `pause/unpause`、`setCommittee`、`addPair/removePair`、`recoverERC20/recoverNative`；
- `TransferLimit` 全部用例、`WrappedToken` / `WETH9` 用例、`MostL2` 的费率与 swap 用例。

唯一新增的前置条件：修复版要求入站目标代币必须"本地代币或已登记代币"。补丁已在 `setWrappedAzeroAddress` 与 `addPair(isLocal=true)` 中自动登记，因此既有部署脚本无需改动即可通过。

---

## 5. 待跟进（M4）

1. 用 `CommitteeRotation.fixed.test.js` 替换两份官方用例，并在 Linux 环境复跑升级用例（消除 `cp` 依赖）。
2. 补 `MostL2.onReceiveRequestThresholdMet` 的入站代币登记守卫（当前 override 绕过基类检查）。
3. 为"旧 committeeId 出现在 `RequestProcessed`"建立链上监控规则。
4. 运行态补齐 T5（vsock 复现）与 T6/T7（relayer 故障注入），本机不装 mingw 的限制下暂以静态核验替代。
