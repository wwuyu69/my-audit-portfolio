# M2 工作台导航 — 双轨验证与漏洞闭环

基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`
性质：含可执行用例与补丁副本；受版本控制文件零改动。

## 一键复现

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\run-m2-matrix.ps1
```

## 文件索引

| 文件 | 内容 |
|---|---|
| `M2-final-report.md` | 总报告：漏洞清单、测试结果、修复 diff、残余风险 |
| `M2-regression.md` | 回归明细：通过率、失败项逐条判定、"业务不回归"的正面证据 |
| `T1-committee-rotation.md` | V-01（Critical）证据链、双轨结果、补丁与残余风险 |
| `T2-single-key-threshold.md` | V-02（Critical，信任模型）配置事实与断言结果 |
| `T3-inbound-asset-registry.md` | V-03（Medium）证据、定级下调理由、`MostL2` 残留 |
| `T5-signer-trust-surface.md` | V-04（High，设计面）静态核验 7/7 与修复建议 R1–R6 |
| `evidence/*.log` | 各套件的原始输出 |

## 一页结论

| 项 | 基线 | 修复态 |
|---|---|---|
| 攻击用例（`_poc_`） | 2/2 成立 | 0/2 成立 |
| 不变量用例（`_holds_`） | 2/4 成立 | 4/4 成立 |
| 配置不变量 | 0/7 | 7/7 |
| 官方套件 | 64/66 | 62/66（2 项环境性 + 2 项用例编码缺陷） |
| 有效业务用例 | 64/65 | **65/65** |

## 阅读顺序

`M2-final-report.md`（结论）→ `M2-regression.md`（数字怎么来的）→ 四份 T 记录（逐条证据）→ `src_fixed/patches/`（改了什么）。
