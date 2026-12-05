# test/kit · 可复用断言脚手架（暂存位）

## 现状

M0 阶段为**空目录占位**。来源为公共模板库 `templates/foundry-invariant-kit`（白名单目录，只读）。

## 为什么还没复制进来

模板库是 **forge / solidity 语法**（`GhostLedger.sol`、`LogTools.sol`、`InvariantKitBase.sol`、`Mocks.sol`、`InvariantSpec.sol.template`），而被审工程是 **hardhat 2.9 + truffle5 插件 + solc 0.8.9（istanbul）**。直接混入会出现两套运行时并存、编译源集混乱的问题。

## M1 末必须做出的选择

| 方案 | 做法 | 代价 | 适用 |
| --- | --- | --- | --- |
| A. 沿用 hardhat | 用 mocha + chai + `@nomiclabs/hardhat-web3` 重写双轨断言，模板仅作方法论参照 | 需自写日志过滤与镜像记账工具 | 改动最小，编译产物与被审一致 |
| B. 引入 foundry 作为第二运行时 | `forge init` 到 `_audit_cache/`，用 remappings 指向 `bridge/contracts`，复制 kit | 需锁 `solc 0.8.9`、处理 zeppelin 相对 import、双份编译 | 不变式表达力更强，适合 I1/I2/I10 |

默认倾向：**A 为主轨（PoC 复现）、B 为补充轨（复杂不变量）**，两者都只在审计目录内运行，不改 `bridge/`。

## 若选 B 的关键配置

```toml
# _audit_cache/foundry.toml（示意，M1 再落地）
[profile.default]
src = "contracts"
test = "test"
solc_version = "0.8.9"
evm_version = "istanbul"
optimizer = true
optimizer_runs = 200
remappings = ["forge-std/=lib/forge-std/src/"]
```

## 三条硬约定（模板库既有经验，直接沿用）

1. `sut` 与 `asset` 必须在部署钩子里显式赋值。
2. 断言函数不能标 `view`（forge 会报 `solc Error 8961`）。
3. 断言前先按 topic 过滤日志，不能按 `logs.length` 计数。
