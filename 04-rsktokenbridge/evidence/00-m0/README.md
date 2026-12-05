# M0 工作台索引

`04-rsk-tokenbridge` 审计现场。基线 commit `29f0ac0f93a9bb49e90d7cebae614e1236864fec`。

## 目录树

```
04-rsk-tokenbridge/
├─ 00-m0/                        M0 工作台与基线锁定（本阶段）
│  ├─ README.md                  本索引
│  ├─ M0-task-card.md            任务卡
│  ├─ scope.md                   范围与授权声明
│  ├─ isolation-rules.md         防污染隔离规则
│  ├─ pollution-register.md      污染源登记表（仅路径）
│  ├─ baseline.md                基线记录（commit / status / 锁 / 工具链）
│  ├─ sanitization-checklist.md  脱敏与去机痕化自检
│  └─ _baseline/                 原始快照与可复跑脚本
├─ 10-m2/                        源码测绘与逐模块审计
│  ├─ _inventory/                契约清单、角色表、调用图
│  └─ findings/                  发现项（逐条带证据）
├─ 20-m3/                        PoC 与修复验证的过程材料
│  ├─ _poc/                      复现脚本与运行日志
│  └─ _fix-verify/               修复前后对照
├─ 30-report/                    交付报告
│  ├─ draft/                     草稿
│  ├─ final/                     定稿
│  └─ assets/                    图表、数据
├─ src_fixed/                    修复补丁副本（不覆盖 bridge/contracts）
├─ test/                         双轨测试根
│  ├─ _poc_/                     违反态确定性复现（跑绿 = 证据成立）
│  ├─ _holds_/                   不变式断言（跑红 = 证伪成功）
│  └─ kit/                       可复用断言脚手架（来源：公共模板库）
├─ _quarantine/                  污染源隔离登记（不放原件）
├─ _audit_cache/                 编译缓存、运行日志、临时脚本
├─ bridge/                       【被审目录，只读】hardhat 工程与合约源码
└─ docs/                         【被审目录，只读】架构图与地址表（地址不引用）
```

## 阅读顺序

1. `scope.md` —— 先确认边界。
2. `isolation-rules.md` —— 再确认纪律。
3. `baseline.md` —— 最后确认锚点。
4. `pollution-register.md` —— 开工前看什么不能当证据。
5. `sanitization-checklist.md` —— 交付前逐项过。

## 阶段状态

| 阶段 | 状态 | 备注 |
| --- | --- | --- |
| M0 | 已完成 | 基线确认有效（`29f0ac0`） |
| M1 | 已完成 | 架构、资产角色、威胁模型、双轨矩阵；待确认后放行 M2 |
| M2 | 已完成 | F-001/F-002/F-003 全部复现并修复；双态回归 18/18 |
| M3 | 已完成（并入 M2） | 修复合并与回归验证随 M2 一并交付 |
| M4 | 未开始 | 报告定稿 |

---

审计员 · 2026-12-05
