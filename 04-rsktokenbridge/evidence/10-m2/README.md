# 10-m2 · 源码测绘与逐模块审计

M1（测绘）与 M2（审计）的落盘区。

## M1 产出索引

| 文件 | 内容 |
| --- | --- |
| `M1-architecture.md` | 模块清单、入金/出金/投票数据流（Mermaid）、信任边界 B0–B5、九条关键事实 F1–F9、v3→v4 升级兼容观察 |
| `M1-assets-roles.md` | 核心资产 A1–A9、角色 R1–R12、权限矩阵、九条信任假设 T1–T9、集中度观察 |
| `M1-threat-model.md` | STRIDE 总表、九个攻击面 S1–S9 详述、边界映射图、污染源影响自查、五条排除项 |
| `M1-task-card.md` | 阶段结论、M2 三个优先嫌疑点、观察清单、进入 M2 的前置条件 |
| 测试规划 | 见 `../test/M1-test-matrix.md`（双轨矩阵，未落任何用例代码） |

## 子目录

| 路径 | 内容 | 何时产生 |
| --- | --- | --- |
| `_inventory/` | 契约清单（路径 / 行数 / 角色 / 继承关系 / 依赖图）、公开入口表、事件与签名清单、外部调用点清单 | M1 |
| `findings/` | 逐条发现项，命名 `F-<序号>-<短标题>.md` | M2 |

## 发现项模板（固定字段）

```markdown
# F-007 短标题

- 严重度: 高 / 中 / 低 / 信息
- 置信度: 确认 / 待验证 / 排除
- 位置: bridge/contracts/xxx.sol:123-145 (commit 29f0ac0)
- 前置条件: 调用者身份 / 状态前置 / 外部依赖
- 影响: 资产 / 权限 / 可用性
- 证据: 最小复现片段 + 日志或 trace
- 双轨对应: test/_holds_/I?.t.sol#test_holds_xxx / test/_poc_/P007.t.sol
- 修复建议: 补丁要点 + src_fixed/ 路径
```

## 纪律

1. 每条结论必须带 `文件:行号` 与 commit，禁止只写模块名。
2. 引用生成物（`flatten/`、`deployments/solcInputs/`）属违规，见 `../00-m0/pollution-register.md`。
3. 发现项之间不合并：一个根因一条，便于修复与回归对照。
4. 排除项同样落盘（`置信度: 排除` + 排除理由），避免重复劳动。

---

审计员 · 2026-12-05

## M2 产出索引

| 文件 | 内容 |
| --- | --- |
| `findings/F-001-claim-attribution.md` | 嫌疑点 1 的验证记录：漏洞逻辑、双轨结果对比、修复建议、环境基线附录 |
| `../test/_poc_/P01_claim_fallback_redirect.js` | 发送方改写领取对象的确定性复现 |
| `../test/_poc_/P02_zero_receiver_lock.js` | 零地址入金永久停滞的确定性复现 |
| `../test/_holds_/I7_claim_attribution.js` | 托管充足 / 防重 / 守恒 / 缺陷探测器 |
| `../test/lib/system.js` | 双轨共用的系统装配与入金-投票夹具 |
| `../src_fixed/F-001_Bridge.sol` + `F-001.patch` | 修复副本与补丁（编译通过，回归留待 M3） |

### M2 执行状态

| 项 | 状态 |
| --- | --- |
| 环境切换 | 完成（Node 16.20.2 + hardhat 2.9.3，依赖装于审计区） |
| 编译基线 | 完成（84 文件 / 87 产物 / ABI 与仓库 17 项全等 / 跨版本字节码一致） |
| 嫌疑点 1 双轨 | 完成（9 passing，含 2 条 PoC + 4 条不变式） |
| 嫌疑点 2（跨链记账键） | 未开始 |
| 嫌疑点 3（精度与费率） | 未开始 |

### M2 完成状态

| 项 | 状态 |
| --- | --- |
| 环境切换 | 完成（Node 16.20.2 / hardhat 2.9.3 / solc 0.8.9 本地预置） |
| 编译基线 | 完成（84 文件 / 87 产物 / ABI 17 项全等 / 跨版本字节码一致） |
| 嫌疑点 1（F-001 领取归属） | 完成，高危，已修复 |
| 嫌疑点 2（F-002 投票链绑定） | 完成，高危，子项 A 已修复 |
| 嫌疑点 3（F-003 精度与费率） | 完成，高/中，已修复 |
| 合并回归 | 基线态 18/18、修复态 18/18 |

发现记录：`findings/F-001-claim-attribution.md`、`findings/F-002-vote-chain-binding.md`、`findings/F-003-precision-and-fee.md`
最终报告：`../30-report/final/M2-final-report.md`
