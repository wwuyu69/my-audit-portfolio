# T2 验证记录 — 生产配置把委员会退化为单一密钥

- 基线：`9eef7cfd…`
- 用例：`test/_holds_/config/T2_production_threshold.js`
- 补丁：`src_fixed/patches/02-threshold-config.patch` + `src_fixed/config/**`
- 结论：**CONFIRMED（Critical，信任模型层面）**

---

## 1. 问题逻辑

合约层支持 `committee[] + signatureThreshold`，但仓库内**所有对外网络**的部署配置都是单成员 + 阈值 1：

| 配置 | 成员数 | 阈值 | 位置 |
|---|---|---|---|
| Hardhat `sepolia` | 1 | 1 | `eth/hardhat.config.js:112-122` |
| Hardhat `evm_testnet` | 1 | 1 | `eth/hardhat.config.js:141-150` |
| Hardhat `evm_mainnet` | 1 | 1 | `eth/hardhat.config.js:168-177` |
| Hardhat `mainnet` | 1 | 1 | `eth/hardhat.config.js:195-200` |
| `azero/env/mainnet.json` | 1 | 1 | `:3-7` |
| `azero/env/testnet.json` | 1 | 1 | `:3-7` |
| `azero/env/l2_mainnet.json` | 1 | 1 | `:3-7` |
| `azero/env/dev.json`（本地） | 3 | 2 | `:3-9` |

含义：只要单把 EOA 私钥泄露，攻击者即可铸造任意 wrapped 资产、释放全部锁定资产，且无需与其他方串通。多签保护在代码层存在、在部署层不存在。

**与 T1 的关系**：T1 决定"轮换不能撤销历史密钥"；T2 决定"当前密钥一旦泄露即全桥失守"。二者叠加后，桥的安全性等价于单一 EOA 的保密性。

---

## 2. 双轨结果

| 运行 | 配置根 | 结果 |
|---|---|---|
| 基线 | 仓库根 | **0 / 7 通过**（7 项全部 FAIL） |
| 修复态 | `src_fixed/config` | **7 / 7 通过** |

基线输出（节选）：
```
EVM-sepolia      │ 成员数或阈值不足  │ FAIL
EVM-evm_testnet  │ 成员数或阈值不足  │ FAIL
EVM-evm_mainnet  │ 成员数或阈值不足  │ FAIL
EVM-mainnet      │ 成员数或阈值不足  │ FAIL
AZERO-mainnet    │ 中继器数或阈值不足 │ FAIL
AZERO-testnet    │ 中继器数或阈值不足 │ FAIL
AZERO-l2_mainnet │ 中继器数或阈值不足 │ FAIL
```

断言规则（三条同时成立才算通过）：
1. 成员数 ≥ 3；
2. 阈值 ≥ 2 且 ≤ 成员数；
3. 成员地址互不重复；AZERO 侧额外要求 `dev === false`。

---

## 3. 补丁

- `src_fixed/config/eth/hardhat.config.js`：四套生产网络的 `guardianIds` 扩为 3 个占位地址，`threshold` 改为 2（占位地址形如 `GUARDIAN_ADDR_1`，上线前必须替换）。
- `src_fixed/config/azero/env/{mainnet,testnet,l2_mainnet}.json`：`relayers` 扩为 3，`signature_threshold` 改为 2，并加 `_note` 字段说明占位性质。
- 附带改动：`_note` 字段不影响现有加载器（`import_env` 只取已知键）。

**验证边界**：本补丁验证的是"配置结构满足多签基线"，不验证真实密钥的独立性（那属于运维审计）。

---

## 4. 残余风险与建议

1. **占位地址**：补丁中的成员地址是占位符，必须在部署前替换为真实、独立托管的地址；报告中不得出现真实地址。
2. **密钥托管**：三人独立持有、独立硬件钱包/HSM，避免同源派生（`azero/env/dev.json` 的 `//Alice` 类派生方式不得进入生产）。
3. **轮换流程**：配合 T1 补丁，轮换应"先 halt → 清理在途请求 → setCommittee → 验证 → unhalt"。
4. **监控**：对链上 `CommitteeUpdated` 与旧 `committeeId` 的 `RequestProcessed` 建立告警。
5. **定级**：Critical（信任模型），但与代码缺陷分开计分，避免与 T1 重复计入。
