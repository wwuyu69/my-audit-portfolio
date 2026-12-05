# 范围与授权声明 — `05-aleph-most`

## 1. 审计对象

- 代码仓库：`aleph-zero-foundation/most`（本地工作副本 `D:\2024\2026ym\DSH\sj\05-aleph-most`）
- 审计冻结基线：`9eef7cfdf5318e2d29adf50c96dc3514d730ca5b`（`master`）
- 对象构成：
  - `eth/contracts/` — EVM 侧桥合约（`AbstractMost`、`Most`、`MostL2`、`TransferLimit`、`WrappedToken` 等）
  - `azero/contracts/` — ink! 侧合约（`most`、`most-l2`、`token`、`gas-price-oracle`、`ownable2step`、`psp22-traits`、`advisory`、`shared`）
  - `relayer/` — 中继器与签名服务（`relayer`、`signer`、`signer_client`、`signer_tester`、`contracts_azero_client`）
  - `cfg/` — 代币与网络配置
  - 构建与部署脚本：`Makefile`、`eth/scripts/`、`azero/scripts/`、`scripts/`、`docker/`

## 2. 审计目标

1. 跨链消息与签名流程的完整性：中继器、签名器、守卫集合（guardian / committee）的信任假设是否成立。
2. 资产安全：铸造/销毁、包装代币、转账限额（`TransferLimit`）、费率与预言机路径是否可被操纵或绕行。
3. 权限与治理：owner / admin / upgrader 角色的边界，升级与暂停机制是否可被滥用。
4. 状态一致性：EVM 与 Substrate 两侧事件、nonce、重放保护与幂等性。
5. 可重入、重放、双花、跨域竞态等经典跨链攻击面。
6. 部署与配置面：私钥管理、RPC 端点信任、环境变量注入路径。

## 3. 授权与操作前提

- 本审计在**离线工作副本**上进行，所有分析基于冻结基线，不面向任何生产网络发起请求。
- 任何 PoC 仅在本地开发链（`devnet-eth` / `devnet-azero` 或等价本地编排）中执行，不触碰主网/测试网真实资产与真实守护者密钥。
- 委托人确认：具备对该仓库进行安全审计与本地复现的授权；工作副本可自由读写，但**不推送、不改写远端历史**。
- 审计期间产生的所有补丁以副本形式存放于 `src_fixed/`，不回写原仓库受版本控制文件。

## 4. 明确排除

- 第三方/外部依赖源码本身的漏洞（`WETH9`、`USDT`、`StableSwap`、OpenZeppelin、`@chainlink/contracts`、`aleph_client` 等），仅在"集成方式不当"层面评估。
- 项目自带测试套件的质量问题（可引用其覆盖缺口，但不作为缺陷条目）。
- 基础设施与云环境、CI/CD 凭据管理流程的外部审计。
- 依赖供应链（npm/cargo 上游仓库）的完整审计，仅做锁文件与已知高危依赖抽查。

## 5. 交付与保密

- 交付物：M0 基线包、M1 资产与接口清单、M2 不变量模型、M3 验证记录与 PoC、M4 修复建议与复测结论。
- 报告中所有密钥、助记词、令牌、真实生产地址与环境变量一律以 `<REDACTED>` 或占位符（`TARGET`、`RPC_URL`、`TOKEN_ADDR`）呈现。
- 交付物不写入任何工具生成痕迹或协作平台标识，统一以审计员第一人称叙述。

## 6. 变更控制

- 基线一旦确认，任何代码变更必须由委托人书面同意，并在 `00-m0/baseline-lock.md` 追加"基线变更记录"小节（旧 commit → 新 commit、变更原因、影响范围）。
- 未记录的基线漂移视为审计失效，需重新执行 M0 第 3、4 步。
