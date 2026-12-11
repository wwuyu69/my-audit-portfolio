# axelar-amplifier 审计

跨链 GMP 协议审计：CosmWasm 合约族（17 个合约、27 个公共库）与链下守护进程（ampd、ampd-handlers）。

审计基线：commit 6215efe581f6a88abe9cb0ef88eb7a995d0f6fa0（分支 main，标签锚点 multisig-v2.4.3-2-g6215efe5）
代码规模：423 个 .rs 文件，83,874 行
证据等级：静态代码审查 + 算术等价复现（已执行）；Rust 测试已编写未编译

## 漏洞统计

| 定级 | 数量 | 编号 |
|---|---|---|
| Critical | 0 | — |
| High | 1 | F-M2-02 |
| Medium | 3 | F-M2-01、F-M2-04、F-M2-03 |
| Low | 1 | F-M2-05 |
| 结构性风险（不打分） | 1 | F-M2-06 |
| 已排除的误报 | 4 | 见 M2 报告第 4 节 |

CVSS 3.1 基线分数：7.1 / 6.1 / 5.3 / 4.1 / 2.8

High 条目：multisig 的 RegisterVerifierSet 接受任意签名集合，无来源校验，写入无事件可审计。

## 文档

- M1-THREAT-MODEL.md：10 条信任边界的可控性判定、8 类攻击面枚举、38 条验证清单
- M2-VALIDATION.md：TOP 3 验证过程、配置防御专项、5 条定级的完整推导与 CVSS 向量
- M3-FINAL-REPORT.md：执行摘要、漏洞详情、修复建议、上线前必须修复清单、附录

## 测试与证据

- tests/：3 个 Rust 测试文件（10 个用例，覆盖 9 条清单项）、算术等价复现脚本、放置说明
- evidence/m2-arithmetic-replica.txt：等价复现的执行输出（六组判读，40 余个断言点）

## 上线前必须修复

1. F-M2-02：RegisterVerifierSet 加来源自证（poll 凭据或 service_registry 快照比对）与防回滚校验，并补发事件
2. F-M2-01：domain_separator 加非零校验与跨实例唯一性注册
3. F-M2-04：确认深度加下限，按链硬编码最小安全深度

## 说明

报告内所有路径为仓库相对路径，敏感信息以 <REDACTED> 占位。本目录仅存放归档文件，未执行任何版本控制操作。
