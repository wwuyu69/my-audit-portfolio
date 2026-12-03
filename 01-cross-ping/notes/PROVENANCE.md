# PROVENANCE — 证据包字节级溯源

本文件是 `01-cross-ping` 证据包的**防伪钢印**：它把某一具体提交里 13 个文件的 Git 对象 ID（blob SHA1）与内容哈希（SHA256）固化下来，使任何人无需信任本作品集的自述，就能独立验证"你看到的字节 = 我审查的字节"。

- 用途：可验证性（verifiability），不改变任何发现与评级
- 建立时间：2026-12-03
- 审查者：`wuka`（独立审查者，非项目方成员）

---

## 1. 被固化的快照

| 项 | 值 |
|---|---|
| 提交（commit） | `1e7c41e0593f86f1ca6d19b4d0271c76724b4683` |
| 树（tree） | `da8369621c91a95079769b429cd033ac0e68ed48` |
| 作者 / 提交者 | `wuka <wuka@example.com>` |
| 提交时间 | `2026-12-03 22:08:50 +08:00`（UTC+8） |
| 提交信息 | `Independent security review of 01-cross-ping (I1/I3)` |
| 分支 | `main` |
| 远程 | `https://github.com/wwuyu69/my-audit-portfolio.git` |
| 文件数 | 13（本文件 `PROVENANCE.md` **不在**该提交内，见 §5） |

这是本仓库的 **root-commit**（无父提交），因此 `git rev-parse HEAD` 等于该哈希本身，不存在"历史被改写"的歧义空间。

---

## 2. 文件清单（13 项，按路径排序）

| # | 路径（相对仓库根） | 字节 | blob SHA1（Git 对象 ID） | SHA256（内容哈希） |
|---|---|---|---|---|
| 1 | `01-cross-ping/.gitattributes` | 731 | `a25724274579424212dc596e826d26251f1bb2ad` | `f8683ddd8ece80f29a46c91598c63cac8ebec24015a95c57ed25bf1ed6b1e450` |
| 2 | `01-cross-ping/.gitignore` | 1690 | `707df2e3c35504607c6a7a89299d4493ed5b722c` | `3ff9f3c5b42343e57dac478e37f5232c81bb7bffbb0d398ef57d93c423e7785a` |
| 3 | `01-cross-ping/README.md` | 13249 | `133d5067b83761090b86c2e089e77427edc7971e` | `084a39b727744a5d6bce777c80e5ee08d81893c150d3f72dd39ba3f91e38bb3e` |
| 4 | `01-cross-ping/disclosure_log.md` | 10616 | `ac7b11a3c7bed036e4e559bca643645572ab67d8` | `fc2957b68a160bf6531eef0bb5339d8f3d85452d99cf172aa0bbedc3ec220874` |
| 5 | `01-cross-ping/findings.md` | 16794 | `78cfdbeb7871bae8a968f66dcefc4cb5666a043d` | `a74402d8b982d11a4801f6fd115a65acc060165017ec3e84dd0e1ad476498dfe` |
| 6 | `01-cross-ping/notes/M0-scope.md` | 10379 | `8da671a5d286e688bce1197260280c2e47616b8c` | `19c3cdac6e38942bc56078cb000a8740614ab4d56342d17efaf6c3229f779910` |
| 7 | `01-cross-ping/notes/M1-threatmodel.md` | 13147 | `bec448554308308fbccc823bda7c3272b59445af` | `895c75d64336a1165a15a20c368033cacce43e59f5ead4f3a618bc0bebaaee5e` |
| 8 | `01-cross-ping/notes/M2-poc-run.log` | 2274 | `618ac41906cce94f2a718b8f61df8a4ced11ce2b` | `fae910db533a5ce56746247a471fff7f85e19e3123f57c519970ef202ef5b20e` |
| 9 | `01-cross-ping/notes/M2-poc.md` | 3787 | `c371b2f7765308c4cdf444db9eeefc0e92c13b2e` | `64b1d38a6d7a3c7d033c6b139388ff567dde2fd446056c0d9b2bffdf0df38fd8` |
| 10 | `01-cross-ping/notes/disclosure_log.original-2026-12-03.md` | 9150 | `7e3ba2ba5f2665c932e1afd0c33234368dfab6e0` | `fda78fa250ffe3f75239f3629f48425e9a32db12dc74d64d13ad069305ac65dd` |
| 11 | `01-cross-ping/notes/upstream-communication-draft.md` | 3145 | `b04a6b6bb2fb1900e9f17f94826d7cbe577132ac` | `a3fc6ad0a78ea39b45b1969065ffceb2eac8bf7489a519233d048458fe75eb8f` |
| 12 | `01-cross-ping/poc/exploit.js` | 9267 | `c91476faba59db93d3856ee58194a23fb5960bd6` | `d8c7ca74482ceeb1aa478301ba6b05cf2f8679ca052b5efb7b3176bf330c81e2` |
| 13 | `01-cross-ping/target/ping-receiver.sol` | 382 | `1b5b1afee6562718eb60dc7cc1a90c87c016cd8e` | `ac067edbc65ec7845c083ed1cfda423255b27a710eac030b428b09aecf51a499` |

**交叉印证**：上表第 13 行 `target/ping-receiver.sol` 的 SHA256 `ac067edb…51a499` 与 `findings.md` §7.1 记录的被测源码哈希一致；第 3、5、6–10、12 行的值也与 `README.md` §5 和 `disclosure_log.md` §6 中的记录一致。三处独立记录同源同值，说明作品集内部的哈希声明不是抄来的，而是同一份字节算出三次。

---

## 3. 如何独立验证（三条命令，任选其一即可）

### 3.1 验证提交本身

```bash
git clone https://github.com/wwuyu69/my-audit-portfolio.git
cd my-audit-portfolio
git rev-parse HEAD          # 必须等于 1e7c41e0593f86f1ca6d19b4d0271c76724b4683
git cat-file -p HEAD        # 第二行必须是 tree da8369621c91a95079769b429cd033ac0e68ed48
git log --oneline           # 应只有一条：1e7c41e Independent security review of 01-cross-ping (I1/I3)
```

### 3.2 验证每个文件的内容哈希（SHA256，全平台通用）

```bash
git cat-file -p 1e7c41e:01-cross-ping/README.md | sha256sum
# 期望：084a39b727744a5d6bce777c80e5ee08d81893c150d3f72dd39ba3f91e38bb3e
```

Git 的 `cat-file` 输出的是**存储的原始字节**（本仓库 `.gitattributes` 为 `* -text`，无换行转换），因此与工作区文件哈希一致。

**Windows PowerShell 注意**：不要用 `>` 重定向做这件事——PowerShell 会经过文本解码再编码，字节会被改写（本项目实测：13 个文件全部误报不一致）。必须用 `cmd` 的二进制重定向：

```powershell
cmd /c "git cat-file -p 1e7c41e:01-cross-ping/README.md > n.bin"
(Get-FileHash n.bin -Algorithm SHA256).Hash
Remove-Item n.bin
```

### 3.3 验证 Git 对象 ID（blob SHA1，最强校验）

```bash
git ls-tree -r 1e7c41e
# 应恰好输出 13 行，其 blob SHA1 与 §2 表格 "blob SHA1" 列逐一相同
```

blob SHA1 是 Git 自身的寻址依据：只要 13 个 blob ID 全部吻合且 commit 哈希吻合，就证明仓库对象图与本次固化的快照逐位相同——**这比比对文件内容更强，因为它同时排除了"文件相同但树结构被改"的情况**。

---

## 4. 本文件覆盖的边界

| 覆盖 | 不覆盖 |
|---|---|
| 13 个文件在提交 `1e7c41e` 中的字节未被篡改 | 审查结论本身是否正确（那需要读 `findings.md` 与 `notes/`，并自行复跑 `poc/`） |
| 仓库对象图（tree / blob）与快照一致 | 该快照之后是否有新提交（见 §5，本文件自身的引入即产生新提交） |
| 快照与上游 commit `7e6378ba…` 的关系（`target/` 为逐字节副本） | 上游仓库本身的完整性（那属上游的信任域） |

本文件是**完整性工具**，不是安全担保。它不改变 `findings.md` 中的任何评级或结论。

---

## 5. 关于本文件自身（自引用说明）

- `PROVENANCE.md` **不在** `1e7c41e` 的 13 个文件之中；它是在该提交之后新增的，因此会形成第二次提交。
- 它**无法在正文里写下自己的 SHA256**（写入动作会改变自身内容，属逻辑上的自引用矛盾）。这是设计取舍，不是遗漏。
- 若需验证本文件，请在克隆后执行：

```bash
git log --oneline                                   # 找到包含 PROVENANCE.md 的提交（应为 1e7c41e 之后的 HEAD）
git cat-file -p HEAD:01-cross-ping/notes/PROVENANCE.md | sha256sum
```

  并把结果与该提交在 GitHub 上的显示内容自行比对。原则上：**任何在正文中声称"自己的哈希是 X"的文档都不可信**，本文件也不例外——它对自身的完整性只提供方法，不提供数值。

---

## 6. 修订策略

本文件一经推送即视为**冻结**。若未来需要更新（例如新增第二个审查项目、或快照因修复而变更），应**新增**一个 `PROVENANCE-<commit>.md`，而不是修改本文件——因为修改会使 §1 的提交号与本文件自身内容脱节，钢印即失效。
