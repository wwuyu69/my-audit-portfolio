# M2 测试用例索引

这里放的是可以直接落进 crate 的测试代码，以及一份已执行的等价复现。

## 文件

| 文件 | 目标 crate | 放置路径 | 用例数 | 状态 |
|---|---|---|---|---|
| `tm-gateway-and-axelarnet.rs` | `gateway` / `axelarnet-gateway` | 该文件内含两段，分别放 `contracts/gateway/tests/` 与 `contracts/axelarnet-gateway/tests/` | 5 | 未编译 |
| `tm-threshold-and-quorum.rs` | `axelar-wasm-std` | `packages/axelar-wasm-std/tests/` | 3 | 未编译 |
| `tm-poll-lifecycle.rs` | `axelar-wasm-std` | `packages/axelar-wasm-std/tests/` | 7 | 未编译 |
| `arithmetic-replica.py` | —（Python 等价实现） | 原地运行 | 6 组断言 | **已执行** |

## 覆盖的清单项

- TM-01：outgoing 消息同 ID 同内容幂等 / 同 ID 不同内容拒绝
- TM-07：非参与者投票拒绝、权重不足不产生共识、冲突票不同时达标
- TM-08：同地址二次投票拒绝
- TM-11：票数与 poll 尺寸不符拒绝
- TM-12：过期边界 `>=`、结算边界、结算幂等
- TM-17：阈值下界（>50%）与退化值（0、0/5、5/0、6/5）
- TM-26：重复执行拒绝
- TM-27：payload 校验失败不消耗消息
- TM-28：未批准消息执行拒绝

## 运行

工具链就绪后：

```
cargo test -p gateway
cargo test -p axelarnet-gateway
cargo test -p axelar-wasm-std
```

等价复现（无需 Rust）：

```
python 10-tests/arithmetic-replica.py 20-evidence/m2-arithmetic-replica.txt
```

## 已知需微调处

1. `PollId::from(1u64)`：若该版本用 `PollId::new(1)` 或 `1u64.into()`，改这一处即可。
2. `nonempty::Vec::try_from(participants)`：若构造器叫 `nonempty::Vec::from_vec` 或需要 `TryFrom<Vec<_>>` 显式标注，按编译错误改。
3. `tm-gateway-and-axelarnet.rs` 的第二段 `use` 需按注释替换成 `axelarnet_gateway::state::*`。
