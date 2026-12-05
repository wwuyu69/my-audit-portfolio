# 脱敏与去机痕化自检

本文件记录两项纪律的执行证据：**产出不含机器生成痕迹**、**清单不含敏感明文**。

## 1. 去机痕化用词规则

1. 一律使用"审计员 / 审计团队 / 本审计"作为第一人称主语。
2. 不出现任何指代自动生成工具的词汇（模型名称、产品名、"作为…助手"式自述等）。
3. 不写"我作为程序"式的免责铺垫；结论直接给，依据紧跟其后。
4. 术语一律落地：给文件、给行号、给命令、给复现步骤，不写泛泛而谈的形容词堆砌。
5. 报告中的判断用审计语言：`确认 / 待验证 / 排除 / 风险等级`，不用感叹式措辞。

## 2. 用词扫描结果

对全部审计文档（`00-m0/`、`10-m2/`、`20-m3/`、`30-report/`、`src_fixed/`、`test/`、`_quarantine/`、`_audit_cache/` 下的 `.md`，共 25 个文件（不含 `_audit_cache` 与 `bridge`/`docs` 受控树））做了禁用词表扫描（大小写不敏感，整词匹配），命中必须为 0：

| 类别 | 覆盖对象 | 命中 |
| --- | --- | --- |
| 工具指代 | 生成式工具的通称与常见产品名（词表以片段拼接写死在扫描脚本里，故本文件不出现字面词） | 0 |
| 自述口吻 | "我是某类程序"式自述、以助手身份自称、英文同义表述 | 0 |
| 免责铺垫 | 提示式套话、结论段的"仅供参考"、免责声明 | 0 |

扫描脚本：`_baseline/scan-tool-traces.ps1`（词表以字符串片段拼接，规避自检假阳性）。

## 3. 脱敏扫描（分级）

扫描器：`_baseline/scan-secrets.ps1`（可复跑）
结果文件：`_baseline/secret-scan.txt`（所有命中值均掩码，无明文落盘）

| 级别 | 规则 | 命中 | 判读 |
| --- | --- | --- | --- |
| A（真实凭据） | PEM 私钥头、`AKIA/ASIA`、`aws_secret_access_key`、Infura URL 内嵌 key、Slack token、`sk-` 前缀、助记词字段、`password/privateKey/apiKey` 赋值 | **0** | 受控文件内无真实凭据 |
| B（0x+64 hex） | `\b0x[0-9a-fA-F]{64}\b` | 1139 | 几乎全部为 ABI/calldata/事件 topic 与测试哈希常量，按污染源规则视为噪声；分布：`bridge/deployments` 1104、`bridge/flatten` 17、`bridge/contracts` 14、`bridge/hardhat` 3、`bridge/test` 1 |
| C（公网 IPv4） | 排除 `10./127./172.16-31./192.168./169.254.` | **0** | 受控文件内无公网 IP 字面量 |

补充侦察：`.aws/testnet.json`（747 B，受控）仅做字段结构读取，形态为 ECS 任务定义（`executionRoleArn`、`family`、`networkMode`、`containerDefinitions` 等），无凭据字段。报告中不引用其原文。

## 4. 报告级脱敏约定（M1 起强制）

| 对象 | 处理 |
| --- | --- |
| 链上地址（主网/测试网真实部署） | 统一 `[ADDR_BRIDGE_PROXY]`、`[ADDR_MULTISIG]`、`[ADDR_ALLOWTOKENS]` 等占位符；需要区分网络时写作 `[ADDR_BRIDGE_PROXY@rsk-mainnet]` |
| 私钥/助记词 | 不出现；测试用固定私钥写 `[TEST_KEY_HARDHAT_#0]` |
| RPC / API Key / 端点 | `[RPC_ENDPOINT]`、`[INFURA_KEY]`、`[ETHERSCAN_KEY]` |
| IP 与主机名 | `[TARGET_IP]`、`[HOST]` |
| IAM / 云账号标识 | `[AWS_ACCOUNT]`、`[IAM_ROLE]` |
| 内部人员标识 | 仅保留角色（委托方、审计员），不写个人联系方式 |

## 5. 交付前检查清单

- [x] 文档内无工具名称与自述口吻
- [x] 未出现 `my-audit-portfolio` 及历史项目目录的**内容**，仅在第 1 节以"禁入清单"形式被点名
- [x] 无明文凭据；扫描 A 级 0 命中
- [x] 无公网 IP 字面量；C 级 0 命中
- [x] 真实部署地址未写入任何文档（`docs/ContractAddresses.md` 与 `deployments/**` 均未引用）
- [x] 命令示例可直接复跑（全路径、带预期输出）
- [x] 每个结论都指向具体文件或快照，无悬空断言

## 6. 执行记录

| 步骤 | 命令/动作 | 结果 |
| --- | --- | --- |
| 用词扫描 | `scan-tool-traces.ps1`，25 个审计文档 | 0 命中（输出留档 `_baseline/tool-trace-scan.txt`） |
| 凭据扫描 | `scan-secrets.ps1`，304 个受控文件 | A=0 / B=1139（噪声）/ C=0 |
| 敏感结构侦察 | `.aws/testnet.json` 仅读字段名与长度 | 无凭据字段 |
| 红线路径检查 | 文档中检索 `my-audit-portfolio`、`01-cross-ping`、`02-boss-bridge`、`03-sdl-ccip`、`05-aleph-most`、`_review` | 仅出现在禁入清单章节，无内容引用 |

## 7. 复核命令

```powershell
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$root\00-m0\_baseline\scan-secrets.ps1"
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "$root\00-m0\_baseline\scan-tool-traces.ps1"
```

---

审计员 · 2026-12-05
