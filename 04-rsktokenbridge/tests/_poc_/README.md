# test/_poc_ · 违反态确定性复现

**判据：跑绿 = 证据成立。**

一个用例只证明一件事：在给定前置条件下，攻击路径必然成功，且失败原因唯一（不因余额不足、不因授权过期等旁因误判）。

## 用例命名

`P<发现项序号>_<短标题>.t.sol`（若最终采用 forge）或 `P<序号>_<短标题>.js`（若沿用 hardhat/mocha）。M0 阶段为空，M1 末确定运行时后回填本文件。

## 硬规定（沿用团队既有经验）

1. **先建底仓**：任何转账/铸造类复现，先做一笔真实入金，避免 `ERC20InsufficientBalance(vault, 0, x)` 之类噪声。
2. **失败原因唯一化**：重放类 PoC 先备足 2× 金额，让"余额不足"不再成为第二种解释。
3. **不按日志条数断言**：一次调用常同时产生 ERC20 `Transfer` 与业务事件，必须按 topic 过滤。
4. **断言函数不带 `view`**（forge 语境）：会触发 `solc Error 8961`。
5. **每个用例头部注释四行**：对应发现项编号 / 前置条件 / 预期结果 / 运行命令。

## 运行与留痕

```powershell
# 日志统一落到审计缓存，便于报告引用
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
# hardhat 路线
npm --prefix "$root\bridge" run test 2>&1 | Tee-Object "$root\_audit_cache\poc-$(Get-Date -f yyyyMMdd-HHmm).log"
```

## 与 `_holds_` 的关系

`_poc_` 证明"能破"，`_holds_` 证明"本应不破"。两条轨道指向同一发现项时，报告才成立。
