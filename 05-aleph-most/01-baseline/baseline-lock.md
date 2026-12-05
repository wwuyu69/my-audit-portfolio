# 基线锁定记录 — `05-aleph-most`

> 本记录为审计可追溯性的唯一事实来源。任何后续结论若无法挂到本文件记录的 commit / tree / 锁文件指纹，均视为无效。

## 1. 仓库身份

| 项 | 值 |
|---|---|
| 远端 | `https://github.com/aleph-zero-foundation/most.git` |
| 本地工作副本 | `D:\2024\2026ym\DSH\sj\05-aleph-most` |
| 分支 | `master`（跟踪 `origin/master`） |
| 子模块 | 无（`.gitmodules` 为 0 字节，`git submodule status` 空输出） |
| Git 客户端 | `git version 2.56.1.windows.2`（`D:\Git\cmd\git.exe`，未在系统 PATH 中，需显式指定） |

## 2. 提交锁定

| 项 | 值 |
|---|---|
| HEAD commit | `9eef7cfdf5318e2d29adf50c96dc3514d730ca5b` |
| Tree 对象 | `7d06b5159f51ce6dccf415201ed2e0b031c2078c` |
| 提交者 | Marcin `<marcin.radecki@cardinals.cc>` |
| 提交时间 | `Fri Mar 28 15:00:40 2025 +0100` |
| 提交标题 | `INFRA-105: Bumped Github Runners (#258)` |
| 历史提交数 | 226 |
| 受版本控制文件数 | 221 |

## 3. 工作区状态（M0 起点）

```
$ git status --porcelain=v1 -b --untracked-files=all
## master...origin/master
```

- 仅分支头信息，无任何 `M` / `A` / `D` / `??` 条目 → **M0 起点工作区完全干净，无本地改动、无未跟踪文件**。
- 索引条目指纹（`git ls-files -s` 全文 SHA-256）：`265F13DF26729C36161301943DED449ABE63F794DE5C4E5E5F79F63CD02A6A97`
- M0 结束后再次采集，状态应保持等同（工作台已被 `.git/info/exclude` 屏蔽），见 `evidence/raw/05-git-status.txt` 与 `evidence/raw/05b-git-status-after-workspace.txt`。

## 4. 依赖锁文件状态（共 15 个）

| 锁文件 | 字节 | SHA-256 |
|---|---|---|
| `azero/package-lock.json` | 322109 | `764BE3467A72D09FB4F3783F373B022DE75FE305A593F28DF912513D0A321E7A` |
| `eth/package-lock.json` | 699438 | `8158BB65F03E4B9F74BD5791D0FF7E05AABCCD2963168CC73D99461CACE7C109` |
| `relayer/Cargo.lock` | 223256 | `2667DD864C114C58815C405A2CE07AB14F1B20D767FE2357DF5D84E7035FB959` |
| `e2e-tests/Cargo.lock` | 207245 | `2DD6FFE69398BFA58C2D33FEC63227E82B1FE63090A7F1FE0BFF234859851D47` |
| `azero/contracts/advisory/Cargo.lock` | 28829 | `A607E827CEC8CD8E3E8D2DEB890EE809CF699AF0322A264DFE2CE5108B7CAC44` |
| `azero/contracts/drink-tests/Cargo.lock` | 133421 | `BBBB25CAD74747DB05B71F855BCC4E69276149B6A27AAA108E3FCFBFCF6E8988` |
| `azero/contracts/gas-price-oracle/contract/Cargo.lock` | 29035 | `516F38487C27E36324B84EA82853265E90ECD8333F14A043C66FE493E50BDC4C` |
| `azero/contracts/gas-price-oracle/trait/Cargo.lock` | 29055 | `7893E27790E29255DFCB6714AA8E354BAF09979975E6760EBD3E66A4AD15FD7E` |
| `azero/contracts/most/Cargo.lock` | 29582 | `68F97F7B97B485D4AE300ECC4258AE17E80D68490A5765BB782AF41DD0B89B68` |
| `azero/contracts/most-l2/Cargo.lock` | 29432 | `BD624A0A5BEE182D61F699269665413F1FB8C2E90371F0C860C35D7275F377C7` |
| `azero/contracts/ownable2step/Cargo.lock` | 147340 | `5B2584C71FA1FBD8CEB40F88F12A89A8DED654107D7D87B4ECC951948F288E34` |
| `azero/contracts/psp22-traits/Cargo.lock` | 28756 | `B4FB11049AD3A33866EB2E08B57BBF84A567FEDAA3EE47BC5F5568C54BEEBA88` |
| `azero/contracts/shared/Cargo.lock` | 25940 | `0BB78045C82814CAF9878C725627602673DB665374415ECC46BD7601C66AAE1B` |
| `azero/contracts/tests/Cargo.lock` | 148445 | `424F98EE9BEF31E4C60C721C7E2F76E510E35CBB2153BE76CE064C3D4DA01F9C` |
| `azero/contracts/token/Cargo.lock` | 29053 | `6DF62E29FDE07BC7DD501C550394AC0BC91DA97EF754CBD58617F40658A1B3BA` |

注：`/` 根目录无 `Cargo.toml`，Rust 工作区仅存在于 `relayer/`（5 个成员 crate）；EVM 侧为 Hardhat 工程（无 Foundry 配置，故 `templates/foundry-invariant-kit` 需按 Hardhat 适配后使用）。

## 5. 编译与运行时工具链

| 组件 | 声明（仓库内） | 本机实测 | 结论 |
|---|---|---|---|
| Rust | `rust-toolchain.toml`：`nightly-2024-04-28`；targets `wasm32-unknown-unknown`、`x86_64-unknown-linux-musl`；components `rustfmt`、`clippy`、`rust-src`；profile `minimal` | `cargo` / `rustc` 不在 PATH，`~/.rustup/toolchains` 为空 | **缺口 G1**：M2 前需安装锁定工具链 |
| ink! 测试栈 | `azero/contracts/drink-tests/rust-toolchain.toml`（独立子工具链） | 同上 | 缺口 G1 一并覆盖 |
| Node.js | `.tool-versions`：`nodejs 20.6.0` | `v22.22.3` | **缺口 G2**：版本偏差，需切换 20.6.0 |
| npm | — | `10.9.8` | 可用 |
| pnpm / yarn | 仓库未使用 | 未安装 | 无影响 |
| Docker / Compose | `devnet-eth/devnet-eth-compose.yml`、`devnet-azero/devnet-azero-compose.yml`、`relayer/scripts/*.yml` | 未安装 | **缺口 G3**：本地链编排不可用 |
| Solidity 编译器 | 由 `eth/hardhat.config.js` 指定（未在 M0 读取其编译配置段） | 随 `npm ci` 安装 | 待 M2 确认 |

## 6. 原始证据索引

| 文件 | 内容 |
|---|---|
| `evidence/raw/00-capture-meta.txt` | 采集时间戳 |
| `evidence/raw/01-git-remote.txt` | `git remote -v` |
| `evidence/raw/02-git-head.txt` | `git rev-parse HEAD` |
| `evidence/raw/03-git-branch.txt` | 当前分支 |
| `evidence/raw/04-git-head-commit.txt` | HEAD 提交明细 |
| `evidence/raw/05-git-status.txt` | 工作台建立后 `git status`（干净，工作台已被本地忽略） |
| `evidence/raw/05a-git-status-intermediate.txt` | 仅含 M0 首批 evidence 文件的中间态快照（用于说明工作台确为新建、且非仓库既有内容） |
| `evidence/raw/05b-git-status-after-workspace.txt` | 全部文档写入完成后复采的 `git status`（干净） |
| `evidence/raw/06-git-tree.txt` | `git rev-parse HEAD^{tree}` |
| `evidence/raw/07-tracked-files.txt` | 221 个受控文件清单 |
| `evidence/raw/08-index-entries.txt` | `git ls-files -s`（索引条目 + blob 哈希） |
| `evidence/raw/09-commit-count.txt` | 提交计数 |
| `evidence/raw/10-git-local-config.txt` | 本地 Git 配置 |
| `evidence/raw/11-git-version.txt` | Git 版本 |
| `evidence/lockfile-status.txt` | 锁文件尺寸与 SHA-256 |
| `evidence/secrets-scan.txt` | 敏感信息扫描结果（掩码） |

## 7. 基线变更记录

| 序号 | 日期 | 旧 commit | 新 commit | 原因 | 影响 | 委托人确认 |
|---|---|---|---|---|---|---|
| — | — | — | — | 暂无变更 | — | — |
