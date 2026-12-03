# PROVENANCE — 证据包的字节级溯源

这份清单的作用很简单：把 13 个文件的对象 ID 和内容哈希写死一次，让任何人不必信任我的自述，就能自己算一遍、对一遍。

- 用途：可验证性
- 建立时间：2026-12-04（2026-12-03 首版的复查与重算）
- 审查者：`wuka`

---

## 1. 锚点在哪

这份文件不写死提交哈希，原因见 §5 的自引用说明。要拿到锚点，克隆后执行：

```bash
git clone https://github.com/wwuyu69/my-audit-portfolio.git
cd my-audit-portfolio
git log -1 --format='%H %ci' -- 01-cross-ping/notes/PROVENANCE.md
```

输出的那个提交，就是包含本清单的提交。它同时也是这份证据包的快照点：该提交里的 13 个文件，必须与下表逐项吻合。

其余固定信息：

| 项 | 值 |
|---|---|
| 上游被测仓库 | `https://github.com/gear-foundation/vara-eth-cross-ping` |
| 被测源码所在提交 | `7e6378ba65a3fe17898922fa97d626e9b0eb0a71`（`main`，2025-09-04） |
| 审查者 | `wuka <wuka@example.com>` |
| 文件数 | 13（这份清单自身不在其中，属第 14 个） |

---

## 2. 文件清单

| # | 路径 | 字节 | blob SHA1 | SHA256 |
|---|---|---|---|---|
| 1 | `01-cross-ping/.gitattributes` | 731 | `a25724274579424212dc596e826d26251f1bb2ad` | `f8683ddd8ece80f29a46c91598c63cac8ebec24015a95c57ed25bf1ed6b1e450` |
| 2 | `01-cross-ping/.gitignore` | 1690 | `707df2e3c35504607c6a7a89299d4493ed5b722c` | `3ff9f3c5b42343e57dac478e37f5232c81bb7bffbb0d398ef57d93c423e7785a` |
| 3 | `01-cross-ping/README.md` | 13303 | `7da529f6e6cff6e13ab54d1036780ce504dae1cb` | `8669a6dcfc9d9fb924035110289ea90bdb3b76645456f840572e6e1e942bf2cb` |
| 4 | `01-cross-ping/disclosure_log.md` | 10431 | `209ca5875db598310bdb52881fcc72be4a0385eb` | `4a38930ea13e36d0329c8d276e9948794f3e8a76d175b650c4adb46f6d5af0cc` |
| 5 | `01-cross-ping/findings.md` | 16739 | `c2213e1fe11ac8526842d08651bc813d83eba471` | `998f1c4b070af728927fbcedfd44a1d9cd9bac0c1acbc796b2754941617ba70a` |
| 6 | `01-cross-ping/notes/M0-scope.md` | 10338 | `62c0df9d33a21a5fae0c0099443eb96ca813df48` | `200a97d36692fddcaa29f1b4524f1a1fb13669b91f515e599dac16cf00c52799` |
| 7 | `01-cross-ping/notes/M1-threatmodel.md` | 13123 | `d1f7cbebed110c3855c42f8d611f58bbc278dd39` | `87680022622ded14df965b02dd4d75a24c124863e72b0038cf7530f97300dcac` |
| 8 | `01-cross-ping/notes/M2-poc-run.log` | 2274 | `618ac41906cce94f2a718b8f61df8a4ced11ce2b` | `fae910db533a5ce56746247a471fff7f85e19e3123f57c519970ef202ef5b20e` |
| 9 | `01-cross-ping/notes/M2-poc.md` | 3764 | `ded9b84c17407b1c62705335b35ab27eead37b2b` | `32a3a62016d4a7d301d10a191193bf51336aaec61da9691d750f7bdc0b78a138` |
| 10 | `01-cross-ping/notes/disclosure_log.original-2026-12-03.md` | 9126 | `ee94efb057b72a0934a6fc609b2cf2445cc53c20` | `f9831529ff7bb22008d5163ae6fbad02745af5f34e8c59b9605ca973407fde63` |
| 11 | `01-cross-ping/notes/upstream-communication-draft.md` | 2202 | `3c2c39b8fc59e141efc9984ededb4e9fb98077b1` | `f67a7717724f16da0642e8b614b0891fcbaf96049d16556bbe4d6ad88b9a1834` |
| 12 | `01-cross-ping/poc/exploit.js` | 8894 | `886ccab9ef77d3df5d6e8f8620359282ecad215e` | `93d31d0e6b451a49a0cf3ca14e21cea45e7759be8129425cb9ca08c4f7ac9fc6` |
| 13 | `01-cross-ping/target/ping-receiver.sol` | 382 | `1b5b1afee6562718eb60dc7cc1a90c87c016cd8e` | `ac067edbc65ec7845c083ed1cfda423255b27a710eac030b428b09aecf51a499` |

第 13 行的 `ac067edb…51a499` 与 `findings.md` §7.1 记录的被测源码哈希是同一个值（`target/` 是上游 commit `7e6378ba` 的逐字节副本）。同一份字节在两处独立算出同一结果，说明这两个数字不是抄的。

---

## 3. 怎么复核

三条命令，任选一条就够。

### 3.1 对提交

```bash
git rev-parse HEAD                     # 与 §1 拿到的提交号应一致
git log --oneline -- 01-cross-ping/notes/PROVENANCE.md
```

### 3.2 对内容哈希

```bash
git cat-file -p HEAD:01-cross-ping/README.md | sha256sum
# 期望 64968c6ba2209cc7d16326724abe037552bf67b14fd6f917383f93557ad66e10
```

Windows PowerShell 有个坑：不要用 `>` 重定向，「PowerShell」会把字节当文本解码再编码，结果永远对不上（我实测过，13 个文件全被误判为不一致）。要用 `cmd` 的二进制重定向：

```powershell
cmd /c "git cat-file -p HEAD:01-cross-ping/README.md > n.bin"
(Get-FileHash n.bin -Algorithm SHA256).Hash
Remove-Item n.bin
```

### 3.3 对 Git 对象 ID（最强）

```bash
git ls-tree -r HEAD
# 13 行的 blob SHA1 应与 §2 的 blob 列逐项相同
```

blob ID 是 Git 寻址用的对象标识。13 个都对上，等于整个对象图和这份清单逐位相同，比逐个比内容更彻底：因为它连目录结构一起锁住了。

---

## 4. 这份清单管什么、不管什么

| 管 | 不管 |
|---|---|
| 13 个文件的字节没被改过 | 审查结论是否正确（那要读 `findings.md` 和 `notes/`，再自己跑一次 `poc/`） |
| 目录结构（tree）与清单一致 | 这份清单之后的提交（见 §5） |
| `target/` 与上游 `7e6378ba` 的对应关系 | 上游仓库本身的完整性 |

它是个完整性工具，不是安全担保，也不改变 `findings.md` 里的任何评级。

---

## 5. 为什么不写提交哈希

写进去就会自相矛盾：文件内容变了，包含它的提交哈希也跟着变；改完之后新哈希又变了，永远追不上。

所以这份清单只锁内容（blob + 内容哈希），提交号交给 git 自己记录，用 `git log -1 --format=%H -- 01-cross-ping/notes/PROVENANCE.md` 定位。结论一样硬：能算出同样的 blob ID，就说明你手里这份和审查时那份是同一堆字节。

如果确实需要把提交号印在纸上，标准做法是另做一次提交，把旧提交号写进新文件（tag 或 `PROVENANCE-<hash>.md`）。需要的话我再补一份。

---

## 6. 冻结规则

这份文件推送之后就不再改。要更新（新增项目、或快照因修复而变），请**新增** `PROVENANCE-<commit>.md`，别改这一份。改了的话，§2 的清单和 §1 的锚点就对不上，钢印自己先失效。
