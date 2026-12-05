# 污染源隔离清单 — `05-aleph-most`

> 采集方式：仅对受版本控制文件做**路径级**枚举（`git ls-tree -r --name-only`）与文件名匹配，**未读取下列任何文件正文**。本清单只回答"哪些路径会污染审计视图"，不含内容结论。

## 0. 结论摘要

- 仓库内**不存在**项目方自带的历史审计报告：对 221 个受控文件名做 `audit|report|finding|vuln|exploit|poc|review|security|threat` 匹配，命中数为 **0**。
- 真正的污染源不是"旧报告"，而是四类：①自带测试套件；②第三方/外部合约；③既有设计文档；④devnet 密钥与生产部署配置。
- 合计需隔离路径 **47** 个（含 3 个目录级、6 个密钥文件）。

## 1. A 类：项目自带测试套件（历史测试脚本）

风险：与本次自行编写的 PoC 混淆、被误当作本审计的验证证据、或覆盖同一被测路径导致重复劳动。

```
eth/test/BenchmarkMost.js
eth/test/Most.js
eth/test/MostL2.js
eth/test/TransferLimit.js
eth/test/TestUtils.js
eth/test/WrappedEther.js
eth/test/WrappedToken.js
azero/contracts/tests/lib.rs
azero/contracts/tests/events.rs
azero/contracts/drink-tests/src/tests.rs
azero/contracts/drink-tests/src/utils.rs
azero/contracts/drink-tests/src/wrappers.rs
e2e-tests/src/test/azero_to_eth.rs
e2e-tests/src/test/eth_to_azero.rs
e2e-tests/src/test/mod.rs
relayer/signer_tester/src/main.rs
```

隔离手段：只读参照，不修改、不在其内部新增用例；本次所有验证件落在 `test/_poc_/` 与 `10-m2/invariant/`。

## 2. B 类：第三方/外部组件（非审计对象，禁止作为缺陷结论）

风险：把上游已知问题计为项目缺陷，污染报告可信度。

```
eth/contracts/WETH9.sol
eth/contracts/WETH9-LICENSE
eth/contracts/USDT.sol
eth/contracts/StableSwap/StableSwapTwoPool.sol
eth/contracts/StableSwap/StableSwapLP.sol
eth/contracts/StableSwap/IStableSwapLP.sol
azero/external_artifacts/router.json
azero/external_artifacts/wrapped_azero.json
azero/external_artifacts/wrapped_azero.wasm
azero/external_artifacts/wrapped_azero.contract
```

注：`WETH9`、`USDT`、`StableSwap` 为业界通用实现（含 LICENSE 随附），`external_artifacts` 为已编译外部制品。仅评估"集成/调用方式"，不评估实现本身。

## 3. C 类：既有设计文档（仅作背景，不得引用为证据）

风险：把项目方自述当作事实，掩盖文档与实现的偏差（这类偏差本身是重要发现，但必须先独立验证）。

```
README.md
docs/most_overview.md
docs/relayer_hldd.md
docs/azero_eth_components.iuml
docs/eth_azero_components.iuml
e2e-tests/README.md
azero/contracts/gas-price-oracle/README.md
```

隔离手段：M1 阶段先独立从代码推导信任边界，再与文档比对，差异单独记录。

## 4. D 类：密钥/凭据形态文件（只登记，禁止读取与引用）

风险：审计产物泄露密钥材料；即便为 devnet 固定值，也会被视为失密。

```
devnet-azero/5D34dL5prEUaGNQtPPZ3yN5Y6BnkfXunKXXz6fo7ZJbLwRRH/p2p_secret
devnet-azero/5D34dL5prEUaGNQtPPZ3yN5Y6BnkfXunKXXz6fo7ZJbLwRRH/chains/a0dnet1/keystore/616c70304caa4b14957ad7bf63ef7c2a61dee7085d5ee3629321202550927d8dd4d2c10c
devnet-azero/5D34dL5prEUaGNQtPPZ3yN5Y6BnkfXunKXXz6fo7ZJbLwRRH/chains/a0dnet1/keystore/61757261762202e06c0942dfa7b826dbed7f71c7c58e99de62fb822b7c40ca38b8b97633
devnet-eth/execution/jwtsecret
devnet-eth/execution/keystore/123463a4b065722e99115d6c222f267d9cabb524
devnet-eth/execution/geth_password.txt
```

补充：`devnet-eth/genesis.json`、`devnet-eth/devnet-eth-compose.yml`、`devnet-azero/azero_chainspec.json` 内含同源 devnet 密钥派生材料，按同一规则处理。

隔离手段：不读取、不复制、不计算内容哈希；报告中一律 `<REDACTED>`。

## 5. E 类：生产/测试网部署配置（取值需占位符化）

风险：真实合约地址、端点、节点 IP 外泄。

```
cfg/tokens_mainnet.json
cfg/tokens_testnet.json
cfg/l2_tokens_mainnet.json
cfg/l2_tokens_testnet.json
cfg/tokens_dev.json
azero/env/mainnet.json
azero/env/testnet.json
azero/env/bridgenet.json
azero/env/l2_mainnet.json
azero/env/l2_testnet.json
azero/config.json
```

隔离手段：仅可引用字段名与结构；地址一律 `TOKEN_ADDR` / `BRIDGE_ADDR`，端点一律 `RPC_URL` / `NODE_IP`。

## 6. F 类：构建与 CI 产物面

风险：CI 工作流会读取仓库 Secrets，审计期间若误触发推送将污染远端；本地构建会生成大量噪声文件。

```
.github/workflows/            （3 个 *_check-vars-and-secrets / build-and-push 类可复用工作流）
docker/most_builder.dockerfile
Makefile
```

隔离手段：不推送、不触发 workflow；构建产物只允许落在 `.gitignore` 已覆盖的 `target/`、`node_modules/`、`eth/artifacts/`、`eth/cache/`，或重定向到 `_audit_tmp/`。

## 7. 与 `.gitignore` 的关系

现有 `.gitignore`（50 行）已覆盖：`target/`、`node_modules`、`.env`、`.envrc`、`*.log`、`eth/artifacts`、`eth/cache`、`eth/build`、`build/`、`db/`、`geth/`、`jwt.hex`、`backup-stash/`、`.idea/`，以及 `addresses.json`、`contract_spec.json` 等部署产物。

但它**未覆盖**本次工作台目录（`00-m0/`、`10-m2/`、`20-m3/`、`30-report/`、`src_fixed/`、`test/_poc_/`、`test/_holds_/`、`tools/`、`_audit_tmp/`）。为不改动受版本控制的 `.gitignore`（避免基线漂移），忽略规则写入本地 `.git/info/exclude`，见 `isolation.md` 第 3 节 R1/R2。

---

## 8. 敏感性观察项（M1 补充登记，按委托人指示纳入本清单）

> 以下为 M1 资产梳理过程中确认的**硬编码密钥与明文配置**位置。仅登记"文件:行号"与性质，**不记录任何取值**；报告中一律 `<REDACTED>`。它们既是隔离对象，也是 M1 信任边界划分的直接依据。

### 8.1 硬编码私钥（2 处核心 + 1 处关联）

| # | 位置 | 性质 | 影响面 |
|---|---|---|---|
| `S-1` | `relayer/scripts/run_signer.sh:3–8` | 3 把 ETH 私钥以明文数组形式硬编码，用于本地拉起多签名器 | 若该脚本随镜像/仓库分发，等价于公开三把签名器密钥 |
| `S-2` | `relayer/signer/src/main.rs:191–193` | `ETH_PRIVATE_KEY` 常量硬编码（单测用） | 若被生产构建复用为默认回退值，签名器将以已知密钥启动 |
| `S-3`（关联） | `relayer/relayer/src/main.rs:54`；`eth/hardhat.config.js:9–10` | dev 助记词常量硬编码（用于派生 dev 账户） | dev 模式派生出的地址与密钥可被任何人重算 |

### 8.2 明文配置与日志泄露面

| # | 位置 | 性质 |
|---|---|---|
| `S-4` | `azero/env/dev.json:8`、`azero/env/bridgenet.json:8` | `deployer_seed` 明文（`//Alice` 类开发种子） |
| `S-5` | `relayer/relayer/src/main.rs:169–180` | dev 模式把 32 字节私钥 hex 拼进 `info!` 日志 |
| `S-6` | `relayer/scripts/redis-compose.yml:8–9`、`relayer/src/redis/mod.rs:103–104` | Redis 无口令、无 TLS，游标可被任意改写 |
| `S-7` | `devnet-azero/**/p2p_secret`、`devnet-eth/execution/jwtsecret`、`keystore/*` | 见本文第 4 节 D 类，devnet 密钥载体 |

### 8.3 信任模型退化配置（非密钥，但同等重要）

| # | 位置 | 内容 |
|---|---|---|
| `S-8` | `eth/hardhat.config.js:112–122`、`141–150`、`168–177`、`195–200` | sepolia / evm_testnet / evm_mainnet / mainnet 四套配置均为**单守护者 + 阈值 1** |
| `S-9` | `azero/env/mainnet.json:3–7`、`testnet.json:3–7`、`l2_mainnet.json:3–7` | AZERO 侧三套环境均为**单 relayer + `signature_threshold: 1`** |

对照：仅 `eth/hardhat.config.js:49–54`（development）与 `azero/env/dev.json:3–9` 使用 3 成员 / 阈值 2。

### 8.4 处理规则

1. `S-1`、`S-2`、`S-3` 不作为独立漏洞登记，归入 M1 威胁模型 S4/S9（签名面与信息泄露面），在报告中以"密钥管理观察项"呈现。
2. `S-8`、`S-9` 归入 M1 威胁模型 S2（单密钥信任塌缩），单列为"信任模型与配置基线"，与代码缺陷分开计分。
3. 上述位置在 M2 的任何 PoC 中如需引用，只允许写 `<REDACTED>` 或占位符 `DEV_KEY_1`、`DEV_MNEMONIC`。
4. 本清单不进入对外报告正文，仅作为内部审计底稿的一部分；对外报告的对应章节须二次脱敏。
