# 05-aleph-most — 跨链桥 `most` 安全审计

- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`（`master`，tree `7d06b515…`）
- 结论：4 项发现（2 项 Critical、1 项 Medium、1 项 High），3 项已修复并回归通过，1 项属设计面
- 安全用例通过率：基线 26.7% → 修复态 100%；有效业务用例 100%

## 目录

| 路径 | 内容 |
|---|---|
| `FINAL-AUDIT-REPORT.md` | 终版报告：执行摘要、范围与基线、4 项发现、修复 diff、覆盖率与建议 |
| `01-baseline/` | M0 基线包：任务卡、范围、隔离规则、基线锁定、污染源清单、脱敏自检、原始证据 |
| `02-design/` | M1 结构分析：接口与资产清单、信任边界、STRIDE 模型、双轨矩阵、环境记录 |
| `03-verification/` | M2/M3 验证：4 份 T 记录、回归报告、阶段报告、原始日志 |
| `04-patches/` | 修复材料：两份统一 diff、补丁后合约副本、配置副本、修正用例 |
| `05-tests/` | 双轨用例：`poc/`（证明攻击成立）与 `holds/`（证明不变量） |
| `06-tooling/` | 复现工具：矩阵运行器、配置补丁生成器、敏感信息扫描器 |
| `_archive-meta/` | 本次归档的清单、扫描结论与目标结构说明 |

## 复现

```powershell
# 需在审计工作副本中执行（依赖 eth/ 的 node_modules）
powershell -NoProfile -ExecutionPolicy Bypass -File 06-tooling\run-m2-matrix.ps1
```

## 说明

- 所有用例仅在本地 Hardhat Network 运行，未连接真实网络。
- 文档与补丁中的密钥、助记词、生产地址、节点 IP 均已占位符化或 `<REDACTED>`。
- 归档复制仅执行文件复制，未执行任何 Git 操作。
