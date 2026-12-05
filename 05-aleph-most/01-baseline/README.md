# 审计工作台导航 — `05-aleph-most`（M0）

本目录为审计现场，所有文件均为审计员工作产物，**不进入项目版本库**（忽略规则见 `.git/info/exclude`）。M0 阶段只做基线锁定与隔离，不含任何源码审查结论。

## 目录结构

```
05-aleph-most/
├─ 00-m0/                          M0 基线包（本次交付）
│  ├─ README.md                    本文件：工作台导航
│  ├─ M0-task-card.md              M0 任务卡：目标、交付物、边界、验收
│  ├─ scope.md                     范围与授权声明
│  ├─ isolation.md                 防污染隔离规则（红线 / R1–R9 / S1–S5）
│  ├─ baseline-lock.md             基线锁定记录（commit / tree / 锁文件指纹）
│  ├─ contamination-inventory.md   污染源隔离清单（仅路径）
│  ├─ redaction-selfcheck.md       敏感信息扫描与脱敏自检
│  └─ evidence/
│     ├─ raw/                      命令原始输出（不可二次编辑）
│     ├─ lockfile-status.txt       15 个依赖锁文件尺寸 + SHA-256
│     └─ secrets-scan.txt          敏感信息扫描结果（全掩码）
├─ 10-m2/                          M2 不变量与攻击面建模
│  └─ invariant/                   不变量规格落地处
├─ 20-m3/                          M3 验证过程记录
├─ 30-report/                      M4 报告与修复建议草案
├─ src_fixed/                      修复补丁副本（不回写原文件）
├─ test/
│  ├─ _poc_/                       唯一合法 PoC 落点（eth/ 与 azero/ 分目录）
│  └─ _holds_/                     挂起的未验证假设
├─ tools/                          审计自用脚本（只读 / 脱敏输出）
└─ _audit_tmp/                     临时区，M4 结束整体清理
```

## 各阶段产物流向

| 阶段 | 输入 | 输出 | 落点 |
|---|---|---|---|
| M0 基线与隔离 | 冻结 commit | 基线包、隔离规则、污染源清单 | `00-m0/` |
| M1 资产与接口清单 | `eth/contracts/`、`azero/contracts/`、`relayer/` | 入口清单、资产流向、信任边界 | `20-m3/`（前置清单）+ 报告骨架 |
| M2 不变量建模 | 模板库 `templates/foundry-invariant-kit` + 基线源码 | 不变量规格、攻击面矩阵 | `10-m2/invariant/` |
| M3 验证 | 不变量 + PoC | 可复现验证记录、PoC 代码 | `test/_poc_/`、`20-m3/` |
| M4 修复与复测 | 验证结论 | 补丁副本、复测结论、最终报告 | `src_fixed/`、`30-report/` |

## 三条不可协商的规程

1. **基线不可漂移**：任何结论必须挂在 `9eef7cfdf5318e2d29adf50c96dc3514d730ca5b` / tree `7d06b515…` 上；变更须写入 `baseline-lock.md` 第 7 节。
2. **验证件唯一落点**：只在 `test/_poc_/` 与 `10-m2/invariant/` 新增文件，绝不改 `eth/test/`、`azero/contracts/tests/`、`e2e-tests/src/test/`。
3. **凭据一律掩码**：文档中任何密钥、种子、令牌、真实地址、端点、IP 均为 `<REDACTED>` 或占位符。

## 快速复核（三条命令）

```powershell
$g = 'D:\Git\cmd\git.exe'; $r = 'D:\2024\2026ym\DSH\sj\05-aleph-most'
& $g -C $r status --porcelain=v1 --untracked-files=all      # 期望：无输出
& $g -C $r rev-parse HEAD 'HEAD^{tree}'                     # 期望：9eef7cf… / 7d06b51…
& $g -C $r check-ignore -v 00-m0/M0-task-card.md            # 期望：命中 .git/info/exclude
```
