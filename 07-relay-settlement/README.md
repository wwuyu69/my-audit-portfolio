# 07 — Relay Settlement

| 项 | 内容 |
|---|---|
| 目标 | `relayprotocol/relay-settlement`（多链结算协议，开源） |
| 基线 | `e7843b64fa1cffb22600614022f3fb5731162f62`（tag `v0.0.8`） |
| 范围 | Hub 链 EVM 合约、EVM/SVM 存管、11 个 payload builder、价格与限额组件 |
| 方式 | 静态白盒 + 本地 Foundry 实测（EVM）+ 逐行推演（SVM） |
| 结果 | 4 High / 4 Medium / 2 Low / 4 Informational |

## 项目结构

协议在一套自有 EVM 链（Hub）上维护跨链余额账本，在源链与目标链各部署一套存入/放款合约，并由链下签名者把 Hub 的提款意图翻译成目标链指令。资金路径为：源链 depository 收款（仅发事件）→ 链下 oracle 签署 `Execution` → `RelayInbox` 在 `RelayHub` 增减 ERC-6909 余额 → `RelayAllocator` 销毁余额并调用 payload builder 产出待签摘要 → 签名者对目标链放款。

三类运行时：Hub 合约族（`contracts/relay-chain`，含自建链与 11 个跨 VM 的 payload builder）、EVM 存管与 xERC20（`contracts/depository-evm`、`contracts/xerc20`）、Solana 程序（`contracts/depository-svm`、`contracts/router-svm`、`contracts/gateway-depository-svm`）。

## 结论

链上代码的职责是"忠实执行被签名的意图"，不是"验证意图是否为真"。安全下限由两个信任根决定：`ORACLE_ROLE` 背后的多签，与 `RelayAllocator` 的 owner。代码中的限额、幂等、最低输出只限制这两个根失效时的损失形状。

本轮未发现无需前置条件即可凭空产生或大额转移资产的路径。需要排期的四条：

| 编号 | 结论 | 等级 |
|---|---|---|
| F-01 | `BasicCallResolver.execute` 无调用者校验，残留资金任何人可取，且能以 resolver 身份执行任意调用 | High |
| F-02 | Lighter 提现手续费在 Hub 侧恒为零，每次正常提现都由协议代付，可无限重复 | High |
| F-03 | `MINT` 的 `hubTokenId` 与提款侧推导值之间没有校验，记账桶与扣账桶可分离 | High |
| F-04 | 单个失效的幂等 source 停摆全部结算，source 为 add-only 且存储指针不可替换 | High |

另有 4 条 Medium（SVM 单钥约束、`tokenId` 拼接歧义、非原子性与 nonce 抢占、压价放大限额）、2 条 Low（静默换钥与轮换不迁移、bundle bump 非 canonical）、4 条 Informational。完整定义见 `findings.md`，逐条详情见 `report/FINAL-AUDIT-REPORT.md` 第 6 节。

## 目录

```
07-relay-settlement/
├── README.md                  本文件：范围、结论、结构
├── scope.md                   审计范围、方法、信任假设、局限
├── findings.md                14 条发现的索引（等级、位置、一句话结论）
├── report/
│   ├── FINAL-AUDIT-REPORT.md  定稿报告（含行号、攻击路径、PoC 结果、修复建议）
│   └── EXECUTIVE_SUMMARY.md   可转发摘要
├── poc/
│   ├── README.md              如何补齐源码与依赖后运行
│   ├── foundry.toml           构建配置（remapping 指向 vendor/）
│   └── test/                  6 组用例 + 2 个辅助文件，共 15 个用例
├── notes/
│   ├── M1-architecture-and-trust.md   信任边界与攻击面分组
│   └── M2-verification.md             验证过程与与 M1 判断的差异
└── evidence/
    └── poc-run.log            15 个用例的原始运行输出
```

## 复现

PoC 依赖被审源码与两个第三方库，按 `poc/README.md` 补齐后执行：

```powershell
cd poc
forge test
# Ran 6 test suites — 15 tests passed, 0 failed, 0 skipped
```

## 三条值得单独记住的架构事实

1. **SVM 侧不存在链上多签**：提款验签要求前一条指令恰为 144 字节的 `ed25519_program` 且公钥逐字节匹配，多签程序与其 PDA 都产不出这样的指令。EVM 侧的 allocator 可以设成多签合约，SVM 侧在结构上不行。
2. **burn 与放款没有原子性**：Hub 上的提现以余额被销毁为完成标志，目标链失败不会回滚；链上没有 cancel、refund 或"待确认"状态，补救只能补付，而补付与重复支付在链上不可区分。
3. **限额与费用不是安全边界**：`rateLimiter = 0` 跳限额、`feeCalculator = 0` 跳费用，均由签名内容决定；限额按 USD 折算且价格在分子，价格被压低时单窗口容量成比例放大。

## 局限

生产风控参数与多签构成未提供，按最坏情况推演；链下仓库 `relay-protocol-oracle` 不在范围内，幂等键与存款去重逻辑以假设形式表述；SVM 侧无 Rust 工具链，结论为静态推演；目标仓库自带的三份历史审计报告未打开，本目录结论独立于既有材料。
