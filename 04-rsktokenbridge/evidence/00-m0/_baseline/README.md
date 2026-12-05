# 基线快照与脚本

本目录所有内容均为 **M0 采集的原始证据**，只增不改。需要更新基线时新建带日期的副本，不覆盖原件。

| 文件 | 说明 |
| --- | --- |
| `git-head.txt` | HEAD 全哈希 / 分支 / describe 描述 |
| `git-log.txt` | 最近 20 条提交 |
| `git-remote.txt` | 远端、本地分支、标签 |
| `git-status-clean.txt` | 首次 status 快照（含审计目录自身的 2 条产物，仅作时序留痕） |
| `git-status-ignored.txt` | 含忽略项的 status |
| `git-status-post-exclude.txt` | 追加本地排除规则后的 status（空） |
| `git-baseline-verification.txt` | 以 HEAD 为参照的 7 项完整性验证 |
| `tracked-manifest.txt` | 304 个受控文件清单 |
| `file-tree-top2.txt` | 受控文件树 |
| `ignore-snapshot.txt` | 两级 `.gitignore` 原文 |
| `tool-versions.txt` | 工具链版本快照 |
| `hashes.txt` | 关键文件 SHA-256、锁文件信息 |
| `secret-scan.txt` | 分级脱敏扫描结果（全掩码） |
| `scan-secrets.ps1` | 扫描脚本，可复跑 |

## 复跑

```powershell
& "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" `
  -NoProfile -ExecutionPolicy Bypass `
  -File "D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge\00-m0\_baseline\scan-secrets.ps1"
```

注意：脚本以 UTF-8 BOM 保存；若用编辑器另存为无 BOM，Windows PowerShell 5.1 会按本地代码页解析导致中文乱码，需保持 BOM。
