# PoC 工程说明

本目录含六组 Foundry 用例，覆盖报告中 F-01、F-02、F-03、F-04、F-09 五条发现。审计执行时，用例通过 remapping 只读引用被审仓库的源码；本目录不随附该源码与第三方依赖，因此首次运行前需要按下面三步补齐。

## 一、补齐被测源码

把被审快照（`relayprotocol/relay-settlement` @ `e7843b6`）的两个目录复制到 `vendor/`：

```
vendor/relay-chain/      ←  contracts/relay-chain/contracts/
vendor/depository-evm/   ←  contracts/depository-evm/src/
```

`vendor/` 已被 `.gitignore` 排除，不会进入版本库。

## 二、补齐依赖

审计时使用的版本：

| 依赖 | 版本 | 来源 |
|---|---|---|
| OpenZeppelin Contracts | 5.3.0 | `contracts/relay-chain/package.json` 声明 |
| solady | `acd959a`（commit） | `contracts/depository-evm/foundry.toml` 的 `[dependencies]` 锁定 |

放置位置：

```
lib/openzeppelin-contracts/contracts/   ← OZ 5.3.0 的 contracts 目录
lib/solady/src/                         ← solady 该 commit 的 src 目录
```

## 三、运行

```powershell
forge test
```

预期输出：

```
Ran 6 test suites — 15 tests passed, 0 failed, 0 skipped
```

原始运行记录见 `../evidence/poc-run.log`。

## 用例清单

| 文件 | 覆盖 | 用例数 | 关键断言 |
|---|---|---|---|
| `test/Poc_ResolverSweep.t.sol` | F-01 | 3 | 无关地址可领走 resolver 余额；resolver 内的调用以 resolver 为 `msg.sender` |
| `test/Poc_LighterFee.t.sol` | F-02 | 3 | 待签 payload 含 5 USDC 费用，`withdrawFee` 为 0；提交后 Hub 只扣本金、无 `WithdrawFeePaid` 事件；三笔累计费用由协议承担 |
| `test/Poc_InboxTokenId.t.sol` | F-03 | 2 | 非规范 `hubTokenId` 的 MINT 执行成功，规范桶余额为 0；对照组两侧一致 |
| `test/Poc_IdempotencyStore.t.sol` | F-04 | 2 | 会 revert 的 source 通过注册探针后，`isExecuted` / `markExecuted` / `RelayInbox.execute` 全部回滚 |
| `test/Poc_SilentRotation.t.sol` | F-09 | 3 | 换钥日志条数为 0；同交易内即时生效；对照组 `setPayloadBuilder` 会发事件 |
| `test/Poc_GatewayRotation.t.sol` | F-09 | 2 | 换钥前存入的 100 USDC 仍记在旧 allocator 名下，换钥后新存入的 50 USDC 记在新名下 |

## 辅助文件

- `test/Vm.sol`：手写的 cheatcode 接口与断言辅助，未引入 forge-std，避免额外依赖影响被测语义。
- `test/TestBase.sol`：断言封装，失败信息即对应不变量。

## 一处需要保留的常量

`Poc_GatewayRotation.t.sol` 中的 `GATEWAY_WALLET = 0x77777777Dcc4d5A8B6E418Fd04D8997ef11000eE` 是 Circle Gateway 的公开部署地址，与被审合约 `RelayGatewayDepository.GATEWAY_WALLET` 一致。用例通过 `vm.etch` 在该地址放置 mock 实现，因此这个常量必须保留原值才能运行；它属于公开协议配置，不是凭据。

## 运行环境

审计执行环境：Foundry 1.10.1、solc 0.8.28（EVM `cancun`）、Windows NT 10.0.19041。SVM 侧无 Rust 工具链，相关结论为静态推演，不在此目录内。
