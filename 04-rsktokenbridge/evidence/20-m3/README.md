# 20-m3 · PoC 与修复验证

存放 PoC 的**过程材料**（脚本、运行日志、trace、对照数据）；可入库的正式用例放在 `../test/_poc_/` 与 `../test/_holds_/`。

## 子目录

| 路径 | 内容 |
| --- | --- |
| `_poc/` | 复现脚本、hardhat 任务、运行日志（`*.log`）、gas 与 trace 导出 |
| `_fix-verify/` | 修复前后对照：基线运行结果 vs `src_fixed/` 应用补丁后的结果 |

## 双轨约定（沿用团队既有方法论）

| 轨道 | 位置 | 通过判据 |
| --- | --- | --- |
| `_holds_` | `test/_holds_/` | 不变式断言**跑红** = 证伪成功 |
| `_poc_` | `test/_poc_/` | 违反态**跑绿** = 证据成立 |

只留一种轨道不足以支撑报告：只有红灯说不清怎么破，只有 PoC 说不清对应哪条不变式。

## 本项目的技术口径

- 被审工程为 hardhat + truffle5 插件栈，`solc 0.8.9`，`evmVersion = istanbul`。
- 公共模板库的 `foundry-invariant-kit` 为 forge 语法；是否引入 foundry 作为第二运行时，待 M1 末评估（见 `../test/kit/README.md`）。
- 若沿用 hardhat：`npx hardhat test test/_poc_/*.js --network hardhat`，日志写入 `_poc/run-<date>.log`。

---

审计员 · 2026-12-05
