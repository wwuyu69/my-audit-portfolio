# foundry-invariant-kit

双轨不变式测试脚手架。从 `02-boss-bridge` 审计里提炼，抽掉了所有项目专有名词，只保留可复用的骨架。

- `_holds` 轨：把不变式写成"**应当成立**"的断言。**跑红 = 证伪成功**。
- `_poc` 轨：把违反态写成**确定性复现**。**跑绿 = 证据成立**。

只留红灯说不清怎么破的；只留 PoC 又说不清对应哪条不变式。两轨合起来才够写进报告。

## 目录

```
test/kit/
├── GhostLedger.sol            链下镜像记账（credit / debit / outstanding / maxSingle）
├── LogTools.sol               按 topic0 / emitter 过滤日志，`_only()` 取唯一一条
├── InvariantKitBase.sol       演员表 + 部署钩子 + 双轨断言工具
├── Mocks.sol                  ReturnsFalseERC20 / FeeOnTransferERC20
└── InvariantSpec.sol.template 复制即用的用例骨架（后缀非 .sol，不被编译）
```

## 在下一个项目（如 `03-sdl-ccip`）里怎么用

```bash
# 1) 复制骨架（只复制 kit，不要复制 .template）
cp -r my-audit-portfolio/templates/foundry-invariant-kit/test/kit \
      my-audit-portfolio/03-sdl-ccip/audit-baseline/<commit>/test/kit

# 2) 确认 remapping 与 solc 版本
#    foundry.toml 至少要有：
#      solc_version = "0.8.20"（或与被审代码一致）
#      remappings = ["forge-std/=lib/forge-std/src/",
#                    "@openzeppelin/contracts/=lib/openzeppelin-contracts/contracts/",
#                    "ds-test/=lib/forge-std/lib/ds-test/src/"]

# 3) 起第一个 spec
cp test/kit/InvariantSpec.sol.template test/I1_<topic>.t.sol
#    改名并在 _deploySystem() 里设置 sut / asset

# 4) 跑
forge test --match-test "_poc_"  -vv     # 期望全绿
forge test --match-test "_holds" -vv     # 期望 6 红 1 绿那种形态
forge test -vv                            # 全量
```

## 三条硬约定

1. **`sut` 与 `asset` 必须在 `_deploySystem()` 里赋值** —— `_fund/_balanceOf/_assertCollateralCoversCredit` 全部依赖它们。
2. **测试函数不能标 `view`** —— forge-std 的 `assert*` 会写日志，标了直接 `solc Error 8961`。
3. **断言前先过滤日志** —— 一次业务调用通常同时产生 ERC20 `Transfer` 与业务事件，按 `logs.length` 断言必然错位。

## 常用写法

```solidity
// 抵押覆盖授信
_depositAs(alice, 10e18);
_assertCollateralCoversCredit("collateral must cover outstanding credit");

// 证伪：凭空授信
vm.recordLogs();
vm.prank(attacker);
sut.call(abi.encodeWithSignature("deposit(address,address,uint256)", sut, attacker, 10e18));
Vm.Log[] memory evs = _logsByTopic0(vm.getRecordedLogs(), DEPOSIT_SIG);
assertEq(evs.length, 1, "event emitted anyway");
_credit(10e18);
assertGt(ghostOutstanding(), _balanceOf(sut), "credit > collateral");

// 修复验证：被特定错误拦截
_mustRevertWith(sut, abi.encodeWithSignature("deposit(...)", victim, attacker, 1e18),
                SUT.CallerNotDepositor.selector, "must block third-party deposit");
```

## 从 boss-bridge 实战里换来的 5 个坑

| 坑 | 症状 | 正确做法 |
| --- | --- | --- |
| 给断言函数标 `view` | `Error (8961): Function cannot be declared as view` | 去掉 `view` |
| 按 `logs.length` 计数 | 期望 1 得到 2 | 用 `_logsByTopic0` 过滤 |
| 忘了 `abi.encode` 的 `bytes` 长度字 | 长度断言差 32 字节 | `96 + 32 + ceil32(data.length)` |
| 自转账类 PoC 无底仓 | `ERC20InsufficientBalance(vault, 0, x)` | 先做一笔真实入金建立底仓 |
| 重放类 PoC 无余额余量 | 第二次失败原因是"余额不足"，把结论带偏 | 先备足 2×amount，让失败原因唯一化 |

## 配套的 7 条候选不变式模板

新项目立项时照着填，能覆盖跨链/托管/金库类合约的绝大部分结构性问题：

| ID | 不变式 | 可表达性 |
| --- | --- | --- |
| I1 | 托管余额 ≥ 未兑付授信累计 | 合约有累计量 ⇒ 直接断言；没有 ⇒ `GhostLedger` |
| I2 | 每笔入金至多一次兑付 | 需链上唯一 id；没有则属"链上不可表达" |
| I3 | 授权签名绑定 用户+金额+nonce+域 | 检查 EIP-712 / nonce / deadline 三者齐备 |
| I4 | 限额约束累计而非瞬时余额 | 检查限额判据用的是不是累计变量 |
| I5 | 资金移动只能走唯一路径 | 是否存在通用 `call` / 任意 target |
| I6 | 只有 owner 能动托管资金 | 检查授权额度是否无限、是否存在旁路 |
| I7 | 入金方必须是真实出资方 | 检查 `from` 是否绑定 `msg.sender` |
