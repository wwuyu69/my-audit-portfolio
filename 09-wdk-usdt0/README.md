# 09-wdk-usdt0 审计归档

项目：@tetherto/wdk-protocol-bridge-usdt0-evm（仓库 tetherto/wdk-protocol-bridge-usdt0-evm，USDT0 跨链桥 EVM 模块）

审计基线：commit 9c2028f1d01c5311e5ee33f9216ea8d7339e4b92，分支 main，tag v1.0.0-beta.15

审计分期：M0 基线记录 → M1 威胁建模 → M2 漏洞验证 → M3 终稿

归档日期：2026-12-12

## 漏洞统计

等级 | 数量 | 编号与名称
---|---|---
高危 | 3 | F1 跨链目的地错配（dstEid 覆写）8.1；F2 标准账户路径 OFT 自证缺失导致原生币被任意索取 8.1；F3 4337 路径 helper 授权被劫持 8.1
中危 | 0 | —
低危 | 1 | F4 #42 的 allowance 重置保护可被 RPC 自报 chainId 绕过 3.1
信息级 | 若干 | 错误语义、接口标识不一致、目的链 gas 缺失、lzTokenFee 强制归零等，见终稿 6.5 与 6.6

统计口径：高危 3，低危 1。PoC 用例 7 条，7 条全部复现。

## 目录内容

文件 | 内容
---|---
M0-BASELINE.md | 基线锚定（commit、分支、tag）、23 个受控文件的目录梳理、污染源排查、隔离与脱敏自检
M1-THREAT-MODEL.md | 信任边界模型、双覆写攻击面推演、历史修复穿透、M2 验证清单
M2-VALIDATION.md | 7 条 PoC 的完整代码与执行输出、CVSS 3.1 指标表、helper 风险追查
M3-FINAL-REPORT.md | 终稿：执行摘要、F1-F4 详情、历史修复闭环矩阵、P0-P2 修复策略、上线阻断清单
poc/m1-poc.mjs | M1 阶段的八段观察脚本（S1 至 S8），用于确认参数错配与金额边界的原始行为
poc/m2-validation.mjs | M2 正式 PoC，7 条用例（A1 至 A7），逐条打印交易结构与账户状态，退出码 0 表示全部复现
poc/cvss.mjs | CVSS 3.1 基础分计算脚本，含各敏感度变体
poc/probe.mjs | 运行时冒烟脚本，验证 ethers 是否接受自定义 runner（环境自检）

## PoC 索引

用例 | 目标 | 复现要点
---|---|---
A1 | F1 | targetChain 为 solana、dstEid 指向 EVM 链，收款地址的低 20 字节成为无人持有私钥的地址
A2 | F1 | 使用正牌 OFT 时 dstEid 被覆写，approve 与报价全部合法，链上无异常信号
A3 | F2 | 恶意合约的 quoteSend 直接决定交易的 value，默认配置下无上限
A4 | F2 | 显式配置 bridgeMaxFee 后同一攻击被拦下，证明闸门有效但默认关闭
A5 | F2、历史修复 #66 | 标准账户路径完全不校验 oftContractAddress 的 token 归属
A6 | F3、历史修复 #66 #67 | 伪造 token() 通过全部既有校验，helper 授予第三方的额度在用户授权撤销后仍可被提取
A7 | F4、历史修复 #42 | 仅改变 RPC 自报的 chainId，主网 USDT 的归零动作即从批次中消失

## 复现步骤

    1. 复制 09-wdk-usdt0 到独立工作目录（排除 .git），避免在原仓库内产生依赖
    2. 在该目录执行 npm ci（719 个包）
    3. 执行 npx jest --silent，确认 54 个既有用例通过，作为回归基线
    4. 执行 node poc/m2-validation.mjs，确认 7 条用例全部 REPRODUCED 且退出码为 0
    5. 执行 node poc/cvss.mjs，核对各项评分

## 上线前阻断项

终稿第 7 章列出的六条阻断项：dstEid 交叉校验、OFT 地址白名单、helper 的 _oft 由 SDK 解析、bridgeFee 协议级上限、advanced 参数文档警示、既有 54 例与新增 R1 至 R8 全绿。任一项未完成不建议作为正式版本发布。

## 已知限制

F1、F2、F4 的结论完全由 SDK 侧代码与可执行 PoC 决定。F3 的 SDK 侧缺陷同样可执行复现，但其「资金最终归攻击者」的最后一环依赖 transactionValueHelper 的链上实际部署版本；本报告以 OpenZeppelin 2025-11-03 的公开审计作为旁证，未做部署字节码核对，该条按残留风险保留。

## 脱敏约定

归档文件内的本机绝对路径统一记为 <REDACTED_PATH>；不含私钥、助记词、API Key、真实 RPC 地址；PoC 中的攻击者与受害者地址使用 0x000...deadbeef 一类的占位值；链上公开合约地址仅保留少量用于说明桩路由。

## 格式约定

全部文档为纯文本明文，不使用三反引号代码块，不使用折叠标签，代码与命令一律以四空格缩进呈现。
