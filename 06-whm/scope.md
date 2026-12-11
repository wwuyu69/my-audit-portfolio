# 审计范围

## 对象

| 项 | 值 |
| --- | --- |
| 仓库 | `https://github.com/galacticcouncil/whm.git` |
| 基线提交 | `6952a3034d2a5d647b9406917e5669bb3eb9a180` |
| 树 | `778de42ca4d847ac00944b89b05ad907a4e530b2` |
| 分支 | `master`（与 `origin/master` 同提交） |
| 跟踪文件 | 1049（1019 × `100644`，30 × `100755`） |
| 审计时间 | 2026-12 |

所有结论只对上述提交负责。仓库里同时存在大量未合并分支（`agent/psm-*`、`feat/basejump-*`、`feat/intent-v2` 等 46 个远端引用），它们不在范围内；少数几处只在解释 `master` 上的可疑点时才被引用，且引用处都写了来源。

## 在范围内

- `contracts/src/**` — 53 个 Solidity 文件：`basejump/`、`intents/`、`intents-v2/`、`ntt/`、`oracles/`、`utxo/`、`psm/`、`governance/`、`utils/`，以及根部的 `MessageEmitter.sol` / `MessageReceiver.sol`。
- `crates/near/contracts/{ntt-manager,utxo-withdraw,intent-router}` — NEAR 侧合约。
- `crates/solana/programs/oracle-emitter` — Anchor 程序。
- `agents/relayer` — 仅作为信任边界（它提交的 VAA 由合约自行验签，因此它不是安全边界，只是活性依赖）。
- `migrations/**` — 部署期的授权顺序、阈值、成员集合、所有权终态。
- `contracts/scripts/**` — 用于核对部署后链路是否与迁移声明一致。

## 不在范围内

- `agents/scan`、`agents/broadcaster` 的业务正确性（索引与价格发布的准确性）。
- `chopsticks/**` 探针自身的正确性：视为目标方自带的验证脚本，属不可信输入。
- 前端静态资源（`agents/scan/public/**`）。
- Wormhole 协议本身、OpenZeppelin 库、Aave、NEAR 与 Solana 运行时的实现漏洞。这些按外部依赖处理，只审其在被审合约中的接入方式。
- 任何链上状态。本报告不含任何链上调用，所有"生产部署实际如何"的结论都以仓库内的部署记录为准，并标注未验证。

## 已知局限

1. **没有链上状态**。`deployments/prod/*.json` 是"写入即审计记录"，仓库内无法自证与链上一致。涉及 owner、阈值、历史授权的结论因此止步于"配置如此"。
2. **依赖是编译子集**。`contracts/dependencies/` 中的 OpenZeppelin 只包含编译所需的文件（contracts 35 个、upgradeable 3 个），不是完整包树。补齐方式见 `README.md` 的复现一节。
3. **双轨用例只覆盖两条攻击面**（F-01、F-03）。其余判据写在本次审计的威胁模型矩阵里，未随本报告发布。
4. **仓库自带套件在补丁态有 12 条新增失败**，其中 8 条是用例把缺陷写成了期望，4 条是拒绝的层次变化。详见 `report/FINAL-AUDIT-REPORT.md` §5。
5. **未执行 fork 测试**（需要 `mainnet` / `robinhood` 归档节点）。

## 责任与使用

这是一份独立审计，不是保证。它覆盖的是我在给定提交上读到的代码路径与用离线用例证明的行为，不覆盖部署配置的实际状态、运维实践、经济参数的选择是否合理，也不覆盖第三方协议（Wormhole、Aave、NEAR、Solana）本身。任何一方依据本报告采取行动前，应自行复核对应结论的行号与用例。

报告中的地址、端点与密钥一律以占位符或截断形式出现；发布层经过 14 条规则的脱敏扫描，命中数为 0。
