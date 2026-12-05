# M1 环境就绪记录 — `05-aleph-most`

- 目的：把 M0 记录的 G1–G3 工具链缺口在本机补齐，保证 M2 的编译与双轨测试可以直接开始
- 环境位置：全部位于工作区 `_audit_tmp/`（已被 `.git/info/exclude` 屏蔽），不改动系统 PATH、不改动项目受控文件
- 启用方式：`. .\tools\env.ps1`

---

## 1. 已安装组件

| 组件 | 版本 | 位置 |
|---|---|---|
| rustup | 1.29.3 | `_audit_tmp/toolchain/cargo/bin/rustup.exe` |
| rustc | 1.79.0-nightly (aed2187d5 2024-04-27) | 同上 |
| cargo | 1.79.0-nightly (b60a15551 2024-04-26) | 同上 |
| 工具链 | `nightly-2024-04-28-x86_64-pc-windows-msvc`（active/default） | `_audit_tmp/toolchain/rustup/toolchains/` |
| 组件 | `rustfmt`、`clippy`、`rust-src` | — |
| 目标 | `wasm32-unknown-unknown`、`x86_64-pc-windows-gnu` | — |
| Node.js | v20.6.0（与 `.tool-versions` 一致） | `_audit_tmp/env/node-v20.6.0-win-x64/node.exe` |
| npm | 9.8.1 | 同上 |

## 2. 通道验证

| 验证项 | 命令 | 结果 |
|---|---|---|
| wasm 编译（ink! 合约所需） | `rustc --target wasm32-unknown-unknown --crate-type cdylib` | **通过**，产出 241 B wasm 探针 |
| 宿主链接（MSVC） | `rustc hello.rs -o hello.exe` | 失败：`link.exe not found`（本机无 VS Build Tools） |
| 宿主链接（GNU 备选） | 目标 `x86_64-pc-windows-gnu` 已安装 | **待补**：缺 mingw-w64 的 `gcc.exe`/`ld.exe`，见第 4 节 |
| Node/npm | `node --version`、`npm --version` | `v20.6.0` / `9.8.1` |

证据文件：`00-m0/evidence/env-verified.txt`；安装日志：`_audit_tmp/env-setup4.log`、`_audit_tmp/env-setup.log`。

## 3. 与 G1–G3 的对应

| 缺口 | 状态 | 说明 |
|---|---|---|
| G1 Rust 工具链缺失 | **关闭** | 锁定版本 `nightly-2024-04-28` 已装，wasm 目标可用 |
| G2 Node 版本偏差（22 → 20.6.0） | **关闭** | 便携版 20.6.0 + npm 9.8.1 |
| G3 Docker 缺失 | **保持** | 本地链编排不可用；M2 用 Hardhat Network（EVM）与 `drink!`（ink!）替代，不阻塞主线 |
| G1b 宿主链接器 | **部分** | `x86_64-pc-windows-gnu` 目标已装，但 mingw-w64 工具链未就位；wasm 通道不受影响 |

## 4. 已知限制与规避

1. **宿主链接器缺失（两项）**：
   - MSVC：本机未安装 Visual Studio Build Tools，`x86_64-pc-windows-msvc` 的宿主二进制无法链接。
   - GNU：目标已装但缺 mingw-w64。补齐方式二选一——安装 VS Build Tools，或下载 winlibs 便携包并把其 `bin` 加入 `PATH`（约 276 MB）。
   - 影响面：仅 `cargo test` / `cargo install` 等宿主侧构建；**ink! 合约（wasm 目标）与 EVM 侧（Node）完全不受影响**，M2 的 Top 2 验证（T1 合约测试、T2 配置断言、T5 signer 复现）均可在无宿主链接器的情况下完成。
   - 处置：M2 开工前若需跑 relayer 单测，再补 mingw；否则不阻塞。
2. **执行沙箱限制**：子进程无法写系统临时目录与用户级 `%USERPROFILE%\.cargo`。因此：
   - `CARGO_HOME` / `RUSTUP_HOME` 指向 `_audit_tmp/toolchain/`；
   - `TMP` / `TEMP` 指向 `_audit_tmp/tmp`；
   - 以上均由 `tools/env.ps1` 统一设置。
3. **执行策略**：本机 PowerShell 不允许直接运行未签名脚本。脚本调用需 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File <path>`；`tools/env.ps1` 主要用于阅读环境变量定义，交互时可改为在会话内联设置这三组变量。
4. **不安装 Docker**：M2 不依赖容器；若后续需要 `devnet-eth` / `devnet-azero` 端到端复现，再单独评估。

## 5. M2 编译入口（预期命令形态，尚未执行）

```powershell
# 1) 激活
. .\tools\env.ps1

# 2) ink! 合约（wasm，无需宿主链接器）
cd azero/contracts/most ; cargo build --release --target wasm32-unknown-unknown

# 3) EVM 合约与 PoC（Node 通道）
cd eth ; npm ci ; npx hardhat compile

# 4) relayer 单测（GNU 目标）
cd relayer ; cargo test --target x86_64-pc-windows-gnu
```

> M1 阶段只登记命令形态，不执行（纪律：不跑测试）。
