# 复现工具包

本目录保存审计期间使用的隔离构建配置与辅助脚本，用于在任意机器上原样复跑第 6 节的用例。审计工作区内的临时缓存（依赖树、编译产物、草稿脚本）已在归档时清空。

## 目录

| 文件 | 用途 |
| --- | --- |
| `package.json` | 从受审项目 `bridge/package.json` 复制的依赖声明 |
| `hardhat.config.js` | 隔离构建配置：源码只读引用 `bridge/contracts`，产物落在本目录 |
| `polyfill.js` | 运行期兼容层：为 Node 16 补齐 `ReadableStream`/`Blob`/`File` 等全局对象 |
| `baseline-compile.js` | 采集编译基线（产物哈希 + 与仓库 ABI 比对） |

## 重建步骤

```powershell
# 0) 运行时：Node 16.20.2
$d = '<NODE16_DIR>'
$env:PATH = "$d;$env:PATH"

# 1) 安装依赖（上游锁文件有两个版本字段写成区间，无法用 npm ci；按锁钉定关键版本）
Set-Location <本目录>
npm install --no-package-lock --no-audit --no-fund --ignore-scripts
npm install --no-package-lock --no-audit --no-fund --ignore-scripts `
    hardhat@2.9.3 @nomiclabs/hardhat-truffle5@2.0.3 @nomiclabs/hardhat-web3@2.0.0 web3@1.6.1 cheerio@1.0.0-rc.12

# 2) 预置编译器（内置下载在受限网络下会失败）
#    下载 solc-windows-amd64-v0.8.9+commit.e5eed63a.exe 与 list.json
#    放入 %LOCALAPPDATA%\hardhat-nodejs\Cache\compilers-v2\windows-<arch>\
#    并与 list.json 中的 sha256 核对

# 3) 编译
node -r .\polyfill.js .\node_modules\hardhat\internal\cli\cli.js compile --config hardhat.config.js

# 4) 运行用例（在受审项目根目录下）
$root = '<受审项目根目录>'
node -r .\polyfill.js .\node_modules\hardhat\internal\cli\cli.js test `
  "$root\test\_poc_\P01_claim_fallback_redirect.js" `
  "$root\test\_poc_\P02_zero_receiver_lock.js" `
  "$root\test\_poc_\P03_legacy_vote_reuse.js" `
  "$root\test\_poc_\P04_accept_takeover.js" `
  "$root\test\_poc_\P05_fee_rounding_dust.js" `
  "$root\test\_poc_\P06_claim_truncation.js" `
  "$root\test\_holds_\I2_threshold_binding.js" `
  "$root\test\_holds_\I5_fee_accounting.js" `
  "$root\test\_holds_\I7_claim_attribution.js" --config hardhat.config.js
```

修复态回归：把 `hardhat.config.js` 的 `paths.sources` 指向含修复副本的镜像目录（`contracts/`），并设置环境变量 `AUDIT_FIXED=1` 后重跑同一组用例。

## 说明

- 用例中含一处存储层注写（`hardhat_setStorageAt`），用于忠实还原「升级前遗留票仍在存储中」这一事实；这是复现 F-002 子项 A 的必要条件，不属于测试绕过。
- 所有地址、金额均为测试样本，不含真实凭据。
