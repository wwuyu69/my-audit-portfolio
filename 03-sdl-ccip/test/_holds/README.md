# `_holds` — 性质断言轨道（现状预期 RED）

对应 [`scope.md`](../../00-m0/scope.md) 第 9 节的双轨约定。

## 语义

每个文件断言**系统应当保持的安全性质**（不变量 / 权限 / 会计恒等式）。在未修复的基线上，这些断言**预期失败（RED）**；RED 本身就是"该性质当前不成立"的证据。

- 修复后转 GREEN，才算该性质被真正建立。
- 一条 RED 只证明"性质不成立"，不证明"可被获利"——两者必须在报告里分开写。

## 命名

```
HOLD-<不变量号>-<TM 号>-<短名>.t.sol
例：HOLD-I-02-TM12-accounting-balance-decoupling.t.sol
```

## 运行（独立于 `test/` 原有用例）

```powershell
forge test --match-path "test/_holds/*" -vv
```

## 约束

- **只读 `src/`**：本目录内的测试只 import / 调用 / 断言，绝不修改 `src/`。
- 不依赖 `test/` 下的既有测试合约（尤其 `P15–P18` 历史审计断言），避免结论污染。
- 每个文件必须自带 `setUp()`，可单独运行。
- 断言文案写"应当成立的性质"，不写"疑似漏洞"。

## 索引

| 文件 | 靶点 | 现状 |
|---|---|---|
| `HOLD-I-02-TM12-accounting-balance-decoupling.t.sol` | I-02 / TM-12：会计桶合计 `free+reserved+inFlight` 必须等于金库实际持币 | **RED（2 例）+ 对照 GREEN（1 例）** |
| `HOLD-I-04-queue-liveness.t.sol` | I-04 / TM-05：FIFO 结构（对照）与"存在可支付请求时必须推进"的活性 | **RED（1 例）+ 对照 GREEN（1 例）** |
| `HOLD-I-02-STRICT-fee-must-be-funded.t.sol` | I-02 强化：计入的费用必须由**本次**真实流入支撑（stock → flow 参照系） | **RED（2 例）+ 对照 GREEN（1 例）** |
| `HOLD-I-05-nav-versus-withdrawable.t.sol` | I-05 / TM-03：协议费提取不改变单位权益与可提额度（对照，证伪"双扣"）；无外部占用时全部份额应可兑现 | **RED（1 例）+ 对照 GREEN（2 例）** |
| `HOLD-I-06-pause-freeze.t.sol` | I-06 / TM-06：暂停应冻结状态流转；`reservePaused` 不应剥夺运营者的撤销权 | **RED（2 例）+ 对照 GREEN（1 例）** |
| `HOLD-I-07-forced-enqueue-receiver.t.sol` | I-07 / TM-10：第三方代客入队不得改写赎回收款人 | **RED（1 例）+ 对照 GREEN（1 例）** |
