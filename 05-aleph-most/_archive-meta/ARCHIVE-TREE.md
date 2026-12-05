# 归档准备说明 — 待复制到作品集仓库的目录树清单

- 状态：**仅准备清单，未执行任何复制、未执行任何 Git 命令**
- 基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`
- 机器可读清单：`30-report/ARCHIVE-MANIFEST.csv`（逐文件 SHA-256 + 字节数 + 目标路径）
- 约束：目标仓库 `my-audit-portfolio` 全程未被读取或写入；以下目标结构为本项目自洽方案，落地时以作品集既有命名习惯为准

---

## 1. 目标目录树（建议）

```
my-audit-portfolio/
└─ 05-aleph-most/
   ├─ README.md                          项目入口：范围、结论摘要、复现方式
   ├─ FINAL-AUDIT-REPORT.md              终版报告
   │
   ├─ 01-baseline/                       M0 基线包
   │  ├─ M0-task-card.md
   │  ├─ scope.md
   │  ├─ isolation.md
   │  ├─ baseline-lock.md
   │  ├─ contamination-inventory.md
   │  ├─ redaction-selfcheck.md
   │  ├─ env-verified.txt
   │  └─ evidence/                       原始命令输出、锁文件指纹、敏感扫描结果
   │
   ├─ 02-design/                         M1 结构分析
   │  ├─ interface-asset-inventory.md
   │  ├─ trust-boundaries.md
   │  ├─ stride-threat-model.md
   │  ├─ M1-test-matrix.md
   │  ├─ M1-task-card.md
   │  └─ environment-ready.md
   │
   ├─ 03-verification/                   M2/M3 验证过程
   │  ├─ T1-committee-rotation.md
   │  ├─ T2-single-key-threshold.md
   │  ├─ T3-inbound-asset-registry.md
   │  ├─ T5-signer-trust-surface.md
   │  ├─ M2-regression.md
   │  ├─ M2-final-report.md
   │  └─ evidence/                       双轨、官方套件、配置断言、静态核验日志
   │
   ├─ 04-patches/                        修复材料
   │  ├─ 01-committee-and-dest-token.patch
   │  ├─ 02-threshold-config.patch
   │  ├─ contracts/AbstractMost.sol      补丁后完整副本
   │  ├─ contracts/MostL2.sol
   │  ├─ config/hardhat.config.js
   │  ├─ config/azero-env/{mainnet,testnet,l2_mainnet}.json
   │  └─ tests/CommitteeRotation.fixed.test.js
   │
   ├─ 05-tests/                          双轨用例
   │  ├─ poc/eth/{_setup.js,T1_…,T3_…,T3b_…}
   │  └─ holds/eth/{T1_…,T3_…,T3b_…,T4_…,T14_…}
   │     holds/config/T2_production_threshold.js
   │     holds/relayer/T5_signer_trust_surface.js
   │
   └─ 06-tooling/                        可复现工具
      ├─ run-m2-matrix.ps1
      ├─ patch-config.js
      ├─ scan-secrets.ps1
      └─ env.ps1
```

## 2. 源 → 目标映射

| 源（本项目） | 目标（作品集） | 说明 |
|---|---|---|
| `00-m0/*.md` | `05-aleph-most/01-baseline/` | 保留原文件名 |
| `00-m0/evidence/raw/*`、`evidence/{lockfile-status,secrets-scan,env-verified}.txt` | `01-baseline/evidence/` | 原始输出不二次编辑 |
| `10-m1/*.md` | `02-design/` | 保留原文件名 |
| `20-m2/*.md` | `03-verification/` | 4 份 T 记录 + 回归 + 阶段报告 |
| `20-m2/evidence/*.log` | `03-verification/evidence/` | 原始日志 |
| `30-report/FINAL-AUDIT-REPORT.md` | `05-aleph-most/FINAL-AUDIT-REPORT.md` | 置于项目根 |
| `src_fixed/patches/*.patch` | `04-patches/` | 统一 diff，可直接 `git apply` |
| `src_fixed/eth/contracts/{AbstractMost,MostL2}.sol` | `04-patches/contracts/` | 只复制被修改的两个文件，不复制其余未改动副本 |
| `src_fixed/config/eth/hardhat.config.js`、`src_fixed/config/azero/env/*.json` | `04-patches/config/` | AZERO 环境文件建议压平为一层 |
| `src_fixed/eth/test/CommitteeRotation.fixed.test.js` | `04-patches/tests/` | 修正后的官方用例 |
| `test/_poc_/eth/*`、`test/_holds_/eth/*` | `05-tests/poc|holds/eth/` | 保留文件名以便与 T 编号对应 |
| `test/_holds_/config/*`、`test/_holds_/relayer/*` | `05-tests/holds/config|relayer/` | — |
| `tools/{run-m2-matrix,patch-config,scan-secrets,env}.ps1|js` | `06-tooling/` | `setup-toolchain.ps1` 视需要附带 |

## 3. 明确不归档的内容

| 项 | 原因 |
|---|---|
| `_audit_tmp/`（含 781 MB 工具链、node 便携版、npm 缓存、临时探针） | 环境产物，可重建 |
| `eth/node_modules/`、`eth/artifacts*/`、`eth/cache*/`、`eth/contracts_fixed/` | 构建产物 |
| `eth/hardhat.fixed.config.js` | 本项目专用的编译切换开关，说明见报告第 5.3 节 |
| `node_modules` 目录联接（仓库根） | 运行期链接 |
| `src_fixed/eth/contracts/` 中未修改的 14 个文件 | 与基线一致，无信息增量 |
| `.git/info/exclude` 的本地忽略项 | 属本地配置，不入归档 |

## 4. 复制计划（仅文本，未执行）

```powershell
# 目标根（示例）
$dst = 'D:\2024\2026ym\DSH\sj\my-audit-portfolio\05-aleph-most'

# 1) 目录
'01-baseline','01-baseline/evidence','02-design','03-verification','03-verification/evidence',
'04-patches','04-patches/contracts','04-patches/config','04-patches/tests',
'05-tests/poc/eth','05-tests/holds/eth','05-tests/holds/config','05-tests/holds/relayer','06-tooling' |
  ForEach-Object { New-Item -ItemType Directory -Force -Path (Join-Path $dst $_) | Out-Null }

# 2) 文档
Copy-Item 00-m0/*.md                                     $dst/01-baseline/
Copy-Item 00-m0/evidence/*.txt                           $dst/01-baseline/evidence/
Copy-Item 00-m0/evidence/raw/*                           $dst/01-baseline/evidence/
Copy-Item 10-m1/*.md                                     $dst/02-design/
Copy-Item 20-m2/*.md                                     $dst/03-verification/
Copy-Item 20-m2/evidence/*.log                           $dst/03-verification/evidence/
Copy-Item 30-report/FINAL-AUDIT-REPORT.md                $dst/

# 3) 补丁与副本
Copy-Item src_fixed/patches/*.patch                      $dst/04-patches/
Copy-Item src_fixed/eth/contracts/AbstractMost.sol       $dst/04-patches/contracts/
Copy-Item src_fixed/eth/contracts/MostL2.sol             $dst/04-patches/contracts/
Copy-Item src_fixed/config/eth/hardhat.config.js         $dst/04-patches/config/
Copy-Item src_fixed/config/azero/env/*.json              $dst/04-patches/config/
Copy-Item src_fixed/eth/test/CommitteeRotation.fixed.test.js $dst/04-patches/tests/

# 4) 用例与工具
Copy-Item test/_poc_/eth/*                               $dst/05-tests/poc/eth/
Copy-Item test/_holds_/eth/*                             $dst/05-tests/holds/eth/
Copy-Item test/_holds_/config/*                          $dst/05-tests/holds/config/
Copy-Item test/_holds_/relayer/*                         $dst/05-tests/holds/relayer/
Copy-Item tools/run-m2-matrix.ps1,tools/patch-config.js,tools/scan-secrets.ps1,tools/env.ps1 $dst/06-tooling/
```

## 5. 归档前检查（已在 M3 执行）

1. 逐文件敏感信息扫描：`30-report/ARCHIVE-MANIFEST.csv` 所列文件全部纳入扫描范围，结果为 0 明文凭据（详见 `30-report/ARCHIVE-SCAN.md`）。
2. 路径清理：清单中不存在 `_audit_tmp`、`node_modules`、`artifacts` 等构建产物路径。
3. 一致性：清单中每个文件的 SHA-256 与当前工作副本一致；报告引用的行号均指向基线 `9eef7cfd…`。
4. 目标仓库隔离：`my-audit-portfolio` 未被读取或写入，本清单不含指向该仓库内容的任何引用。
5. 地址与凭据占位化：补丁副本内的成员地址、wAZERO/WETH 地址、dev 助记词均已替换为 `GUARDIAN_ADDR_n`、`RELAYER_ACCOUNT_n`、`REDACTED_WAZERO_L1_n`、`REDACTED_EVM_ADDR_n`、`REDACTED_DEV_MNEMONIC`；证据文件中的 dev 种子已整体掩码为 `<REDACTED_DEV_SEED>`。
6. 扫描结论：72 个待归档文件，13 类规则 **0 命中**，文件哈希与清单一致（见 `30-report/ARCHIVE-SCAN.md`）。
