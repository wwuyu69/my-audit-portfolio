# src_fixed · 修复版副本

## 用途

存放**修复后的源码副本**与补丁，用于回归对照。**不覆盖** `bridge/contracts/` —— 被审目录在整个审计周期内保持只读，这是可复现性的前提。

## 命名

```
src_fixed/
├─ F-007_Bridge.sol            对应发现项 F-007 的修复版
├─ F-007.patch                 统一 diff（相对 commit 29f0ac0）
└─ README.md
```

## 生成方式

```powershell
$root = 'D:\2024\2026ym\DSH\sj\04-rsk-tokenbridge'
# 复制原件后修改
Copy-Item "$root\bridge\contracts\Bridge\Bridge.sol" "$root\src_fixed\F-007_Bridge.sol"
# 生成补丁
& 'D:\Git\cmd\git.exe' -C $root --no-pager diff --no-index `
    -- "bridge/contracts/Bridge/Bridge.sol" "src_fixed/F-007_Bridge.sol" `
    | Set-Content "$root\src_fixed\F-007.patch" -Encoding UTF8
```

## 验证闭环

1. 修补丁 → 编译通过（`solc 0.8.9`，`istanbul`，优化器 200 runs）。
2. `test/_poc_/<对应用例>` 由绿转红（攻击失效）。
3. `test/_holds_/<对应不变式>` 由红转绿（性质恢复）。
4. 结果写入 `20-m3/_fix-verify/`，供报告第 6 章引用。

## 纪律

- 一个发现项一组文件，不混装。
- 补丁必须能独立应用（不含无关格式化改动），否则回归对照失去意义。
- 修复版同样受脱敏约束：不留注释里的调试密钥、不留内部地址。
