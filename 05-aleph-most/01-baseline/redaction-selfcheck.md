# 敏感信息扫描与脱敏自检报告 — `05-aleph-most` M0

- 扫描对象：HEAD `9eef7cf` 下全部受版本控制文件（`git ls-tree -r --name-only HEAD`，221 个）
- 扫描工具：`tools/scan-secrets.ps1`（自研，只读，输出强制掩码；脚本本身不含任何凭据）
- 原始输出：`00-m0/evidence/secrets-scan.txt`（其中所有凭据均已是 `<REDACTED:len=N>` 形式）
- 执行时刻：2026-12-05 14:17:52 +08:00，耗时约 6.3 秒

## 1. 覆盖情况

| 项 | 数量 | 说明 |
|---|---|---|
| 受控文件总数 | 221 | — |
| 逐行扫描 | 215 | 文本类文件 |
| 跳过（二进制/缺失） | 5 | `.png`、`.wasm`、`.contract` |
| 跳过大文件 | 1 | `devnet-azero/azero_chainspec.json`（1.69 MB，另做结构级定向检查，见第 4 节） |
| 行级命中 | 86 条（掩码后落盘） | 含依赖校验和噪声，分类见下 |
| 文件名级命中 | 6 条 | 密钥形态文件 |

## 2. 检测规则集（13 类）

私钥 PEM 头、证书/OpenSSH 钥匙、`0x`+64 hex、裸 64 hex、Substrate 开发种子（`//Alice` 等）、硬编码助记词、云 AK/SK（`AKIA…`）、代码托管令牌（`ghp_`/`glpat-`/`xox`）、通用 API Key 前缀（`sk_live_`/`sk-`）、JWT、赋值型敏感键（`password=`/`private_key:`/`mnemonic:` 等）、URI 内嵌凭据（`scheme://user:pass@host`）、公网 IPv4。

## 3. 命中分类与定性

| 类别 | 命中数 | 定性 | 处理 |
|---|---|---|---|
| `Cargo.lock` 校验和（`checksum = "<64hex>"`） | 39 条（全量约 3940 行） | **非凭据**，为 crates.io 依赖完整性哈希 | 不脱敏，报告不引用 |
| `HEX64-SECRET`（`0x…` 64 hex） | 9 条 | 混合：devnet `jwtsecret`、genesis 填充值、合约 code hash、测试桩常量 | 判定为 devnet 固定值/公开哈希，报告中 `<REDACTED>` |
| `SUBSTRATE-SEED`（`//Alice` 等开发种子） | 4 条 | **devnet 部署种子**，硬编码于 `azero/env/{dev,bridgenet}.json`、`e2e-tests/src/config.rs`、`relayer/signer/src/main.rs` | 报告中 `<REDACTED>`，并作为 M1 "密钥管理"观察项登记（不作缺陷结论） |
| `ASSIGNED-SECRET`（敏感键赋值） | 13 条 | 多数为 `process.env` 读取或文档占位符；**两条需注意**：`relayer/scripts/run_signer.sh` 内含 3 个硬编码 64-hex 私钥（devnet 签名器）、`relayer/signer/src/main.rs` 内含 1 个硬编码 ETH 私钥常量 | 报告中一律 `<REDACTED>`；M1 记为配置面风险 |
| `MNEMONIC-PHRASE` / `CLOUD-ACCESS-KEY` / `VCS-TOKEN` / `JWT` / `URI-CREDENTIAL` / `PUBLIC-IPV4` / 私钥 PEM | **0** | 未发现真实凭据、真实令牌、内嵌口令 URI 或公网 IP 字面量 | 无需处理 |
| 文件名级（`jwtsecret`、`p2p_secret`、`keystore/*`、`geth_password.txt`） | 6 | devnet 密钥载体，内容未读取 | 只登记路径 |

关键说明：`eth/hardhat.config.js` 中的 `ETHERSCAN_API_KEY`、`SEPOLIA_MNEMONIC`、`SEPOLIA_PRIVATE_KEY` 均为 `process.env` 读取（无默认明文字面量），属正确做法；`README.md` 中的 `ETHERSCAN_API_KEY=<YOUR API KEY>` 为文档占位符。

## 4. 超大文件定向检查（`devnet-azero/azero_chainspec.json`，1.69 MB）

未逐行扫描，改为结构级定向匹配，结果全部为 0：

| 检查项 | 命中 |
|---|---|
| PEM 私钥头 | 0 |
| `scheme://user:pass@host` 内嵌凭据 | 0 |
| `AKIA…` 云凭据 | 0 |
| JWT | 0 |
| `"//<字母>` 种子 URI | 0 |
| 硬编码助记词 | 0 |
| `secret`/`private_key`/`password`/`mnemonic`/`api_key` 字段名 | 0 |

顶层结构键：`bootNodes`、`chainType`、`genesis`、`id`、`name`、`properties`、`protocolId`、`runtime`、`telemetryEndpoints` —— 属 devnet 链规格内容，无凭据字段。

## 5. 脱敏自检（产出物侧）

对 M0 已生成的 5 份文档 + 1 份证据文件做反向自检：

- [x] 未出现任何明文私钥、助记词、令牌、API Key。
- [x] 未出现真实生产合约地址、RPC 端点、公网 IP、节点 ID 字面量（节点目录名在清单中以路径形式出现，属必要标识，不含密钥）。
- [x] devnet 密钥材料只以"路径 + 归类"出现，无任何字节内容。
- [x] 扫描原始输出文件本身为掩码输出，不含明文；掩码格式统一为 `前 N 位 + <REDACTED:len=长度>`。
- [x] 文档中不含工具生成痕迹、协作平台标识或非审计员身份表述。
- [x] 未引用任何历史审计项目（`01`–`04`）与 `my-audit-portfolio` 的内容。

## 6. 观察项移交（M1 处理，不在 M0 定论）

1. `relayer/scripts/run_signer.sh` 硬编码 3 个签名器私钥 —— 需确认是否为 devnet 专用、是否随镜像分发。
2. `relayer/signer/src/main.rs` 硬编码 `ETH_PRIVATE_KEY` 常量 —— 需确认默认回退路径是否可被误用于生产构建。
3. `azero/env/{dev,bridgenet}.json` 明文 `deployer_seed` —— 需确认 `azero/env/mainnet.json` 是否同构（当前仅登记，未比对取值）。
4. `.gitignore` 忽略 `addresses.json`、`contract_spec.json`，但 `azero/external_artifacts/*.json` 入库 —— 属外部制品，需确认其来源可追溯性。
