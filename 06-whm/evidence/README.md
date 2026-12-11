# 证据日志

四份 `forge test` 原始输出的副本，掩码后可以原样公开。

| 文件 | 来源 | 内容 |
| --- | --- | --- |
| `baseline-dual-track.log` | `base-forge-test.log` | 基线双轨套件：9 通过 / 4 失败 |
| `fixed-dual-track.log` | `fixed-forge-test.log` | 补丁态双轨套件：9 通过 / 4 失败，失败集合与基线互补 |
| `baseline-repo-suite.log` | `repo-base-forge-test.log` | 仓库自带 616 条用例，基线：600 / 2 / 14 |
| `fixed-repo-suite.log` | `repo-fixed-forge-test.log` | 同上，补丁态：588 / 14 / 14（掩码后副本） |

掩码规则：`0x` + 64 hex → `<HEX32>`，`0x` + 40 hex → `<ADDR>`，公网 IPv4 → `<IP>`，URL → `<RPC_URL>`。被替换的是测试部署地址（`vm.etch` 造出来的代理地址、mock 合约地址）与一处测试错误信息里的合约地址，不是任何生产地址。测试名、通过/失败状态、gas 数字都保持原样。

`-vvv` 的完整 trace 不在此发布：它把 `vm.etch` 的整段部署字节码打印出来，几十 KB 的十六进制噪声对读者没有价值。那些 trace 留在本次审计的工作目录里，本报告引用的关键结论（dispatch 调用体、revert 选择器）都固化在用例的断言里，日志中表现为 `[PASS]` / `[FAIL: …]` 一行。

在本机重跑的办法见仓库根目录 `README.md` 的"如何复现"。
