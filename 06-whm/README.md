# WHM 跨链走廊审计 — galacticcouncil/whm

审计对象是 Wormhole 之上的一组跨链走廊：EVM 合约、NEAR 合约、Solana 程序，以及把它们串起来的消息与资产流转。基线 `6952a30`（`master`，1049 个跟踪文件）。

## 一句话结论

我在这个仓库里找到两个 P1、五个 P2、三个 P3，没有 P0。两个 P1 都和"钱从池子里出去"有关；其中最值得看的一条是 **Basejump 的快路付款在目标链上不检查结算是否真的到账**——同一个仓库的 Intents 两条路径都检查了，这条没检查。我给它写了补丁，并用一对用例证明了前后差异。

## 发现

| # | 发现 | 定级 | 定性 | 补丁 |
| --- | --- | --- | --- | --- |
| [F-01](report/F-01-basejump-settlement.md) | Basejump 快路付款与结算释放解耦 | **P1** | 已证实 | 是 |
| [F-02](report/F-02-landing-authorization.md) | Landing 支付授权不分资产、不分走廊 | **P1** | 已证实 | 否 |
| [F-03](report/F-03-zero-emitter-default.md) | 未绑定链等价于授权零 emitter | P2 | 机制已证实 / 可达性未验证 | 是 |
| [F-04](report/F-04-legacy-bridge-authorization.md) | 历史 bridge 授权未在迁移中撤销 | P2 | 未验证 | 否 |
| [F-05](report/F-05-oracle-source-timestamp.md) | 源价格时间戳在目的链被丢弃 | P2 | 已证实 | 否 |
| [F-06](report/F-06-governance-fast-track.md) | 治理 fast-track 与同一 Safe 跨两链 | P2 | 已证实 / 签名人未验证 | 否 |
| [F-07](report/F-07-fastpath-lost-message.md) | 快路消息丢失后用户无认领入口 | P2 | 已证实 | 否 |
| [F-08](report/F-08-silent-authz-events.md) | 关键授权变更不发事件 | P3 | 已证实 | 否 |
| [F-09](report/F-09-key-hygiene.md) | 仓库内私钥卫生（含一处来源未明） | P3 | 已证实 / 来源未验证 | 否 |
| [F-10](report/F-10-utxo-address-binding.md) | ZecUtxoEmitter 不绑定地址与账户 | P3 | 已证实 | 否 |

完整报告：[`report/FINAL-AUDIT-REPORT.md`](report/FINAL-AUDIT-REPORT.md)。范围与局限：[`scope.md`](scope.md)。

## 主线的观察

缺陷集中的位置有一个共同形状：**同一条走廊家族里，安全断言只落在了部分成员身上。**

- Intents v1 与 v2 的接收端都在付款前读 NTT manager，确认结算已释放（`IntentReceiver.sol:180-193`、`IntentForwarder.sol:160-165`）。Basejump 的接收端没有（`BasejumpReceiver.sol:29-39`）——这是 F-01。
- PSM 的两个合约都用 `emitterFrozen` + 链 pin 关掉了"未绑定链 = 授权零 emitter"这个缺省，并在注释里写明了原因（`HollarBaseFacilitator.sol:139-143`、`HollarBaseVault.sol:257-261`）。消息基类没有，于是 `BasejumpReceiver` 与 `OracleReceiver` 继承了这个缺省——这是 F-03。

这两处的价值不在"找到了一个洞"，而在"同一个仓库里已经存在正确做法，只是没铺开到全部成员"。

## 验证

两条攻击面各一对用例，同一份部署、同一组参数，只改恶意/正常路径：

| 用例 | 基线 | 补丁态 |
| --- | --- | --- |
| 无结算即付款 | PASS | FAIL `SettlementNotAttested` |
| 付款必须以已释放的结算为前提 | FAIL | PASS |
| 零 emitter 被 `BasejumpReceiver` / `OracleReceiver` 接受 | PASS | FAIL `NotAuthorizedEmitter` |
| 零 emitter 被 PSM 拒绝 | PASS | PASS |

基线：9 通过 / 4 失败。补丁态：9 通过 / 4 失败，**失败的集合完全对调**。

仓库自带 616 条用例：基线 600 通过 / 2 失败（fork 用例缺 RPC），补丁态 588 通过 / 14 失败。新增 12 条的逐条定性在完整报告 §5——其中 8 条是「用例把缺陷写成了期望」，它们断言"没有结算也能付"是前提。

## 目录

```
README.md            本文件
scope.md             审计范围、基线、已知局限
report/              完整报告 + 每条发现一页
tests/               双轨用例（_poc_ 证明攻击成立，_holds_ 证明不变量）
patches/             两个补丁的 unified diff
evidence/            已掩码的原始日志
```

## 如何复现

```bash
git clone https://github.com/galacticcouncil/whm.git && cd whm
git checkout 6952a3034d2a5d647b9406917e5669bb3eb9a180
cd contracts && forge soldeer install   # 正常路径；四个依赖的 rev 见 soldeer.lock
```

如果 `soldeer` 在本机装不完（我这台机器上它会中断，并顺手改写 `foundry.toml` 的行尾），就按 `contracts/foundry.toml` 里 `[dependencies]` 的 git rev 手动把四个包放进 `contracts/dependencies/`，目录名必须与 `contracts/remappings.txt` 一致：

```
dependencies/forge-std-1.14.0/
dependencies/wormhole-solidity-sdk-0.1.0/
dependencies/openzeppelin-contracts-5.5.0/
dependencies/openzeppelin-contracts-upgradeable-5.5.0/
```

OpenZeppelin 只需要被编译到的那部分文件就能跑通（我这台机器上是 contracts 35 个、upgradeable 3 个，逐个按钉死的 sha 拉取）。

然后建两个 Foundry 根：一个 `src/` 指向仓库的 `contracts/src`（基线），一个指向打了补丁的副本（补丁态）。两个根的 `test/` 都放本目录 `tests/` 的内容，`dependencies/` 指向同一份依赖。`src` 可以用目录联接，`test` 必须是根内的物理副本——solc 只接受根内的源文件，联接会让每个用例解析成根外的真实路径而被拒绝。

```bash
# 基线
forge test -vvv     # 期望：9 passed / 4 failed
# 补丁态
forge test -vvv     # 期望：9 passed / 4 failed，失败的集合与基线互补
```

补丁可以干净地应用到基线：

```bash
git apply --check patches/0001-messagereceiver-reject-zero-emitter.diff
git apply --check patches/0002-basejumpreceiver-require-released-settlement.diff
```

## 说明

这是一份独立审计，不是保证。范围、方法与局限写在 [`scope.md`](scope.md)。报告里的地址、端点与密钥一律以占位符或截断形式出现；`evidence/` 里的日志在写入前已完成掩码，可以原样公开。

发现按三种定性给出：**已证实**（在读过的代码里找到了确切判定点，并能用用例重放）、**未验证**（我看到的证据只到"配置如此"或"机制如此"，缺链上或运行时的那一半）、**已排除**（查过，确认不可利用，附上理由）。没有第四种。
