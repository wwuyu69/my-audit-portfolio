# _quarantine · 污染源隔离登记

## 原则

**只登记，不移入原件。** 把 `bridge/flatten/`、`bridge/deployments/` 之类的生成物搬走会破坏仓库可复现性（`git status` 立刻变脏）。隔离靠"登记 + 采信度标注"，不靠搬文件。

## 目录内容（M0）

| 文件 | 内容 |
| --- | --- |
| `README.md` | 本说明 |
| （M1 起）`hashes-<date>.txt` | 污染源文件的 SHA-256 快照，用于判断它们是否随源码同步变化 |

## 与 `00-m0/pollution-register.md` 的分工

| 文件 | 回答什么 |
| --- | --- |
| `00-m0/pollution-register.md` | 哪些路径是污染源、为什么、规则是什么 |
| `_quarantine/` | 这些文件的**状态证据**（哈希、体积、最后修改时间），证明"我没有被它们牵着走" |

## 采信度分级

| 级别 | 含义 | 典型对象 |
| --- | --- | --- |
| 事实源 | 可作为结论依据 | `bridge/contracts/**`（当前文本） |
| 上下文 | 辅助理解，不作结论 | `bridge/deploy/`、`bridge/hardhat/`、架构图 |
| 生成物 | 不作事实源，仅交叉核对 | `bridge/abi/`、`bridge/flatten/`、`bridge/deployments/` |
| 先验污染 | 默认不看 | `bridge/slither.db.json` |
| 禁引用 | 不含明文进报告 | `docs/ContractAddresses.md`、`.aws/testnet.json` |
