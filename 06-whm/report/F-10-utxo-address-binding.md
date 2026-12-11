# F-10 · ZecUtxoEmitter 不绑定地址与账户

**定级**：P3 — 已证实（合约侧） — 未补丁（链下）

## 位置

- `contracts/src/utxo/ZecUtxoEmitter.sol:66-84` — `send`
- `contracts/src/utxo/ZecUtxoEmitter.sol:81` — 只按 `nearAccount` 派生收款账户
- `contracts/src/utxo/ZecUtxoEmitter.sol:83` — 把 `zcashAddress` 原样写进事件
- `crates/near/contracts/utxo-withdraw/src/lib.rs:373` — `path_of(address)`

## 路径

`send(uint256 amount, bytes22 zcashAddress, bytes32 nearAccount)` 接受两个**互相独立**的入参：

```solidity
sequence = _bridge(zecNttManager, net, sha256(bytes(_hex(nearAccount))));  // 钱去这里
emit WithdrawRequested(sequence, nearAccount, msg.sender, net, fee, abi.encodePacked(zcashAddress));  // 地址只是事件
```

合约为 `nearAccount` 派生 NTT 收款账户，把 `zcashAddress` 原样写进事件，**不校验二者的派生关系**。Zcash 地址的版本字节校验了（`0x1cb8` / `0x1cbd`），`nearAccount` 的非零也校验了，但两者之间没有任何约束。

## 影响

若链下中继（`agents/utxo`）信任事件里的 `zcashAddress` 而不自行从 `nearAccount` 反推地址，ZEC 会锁在一个无法提现的账户上——资金到了 NEAR，但没有任何一把密钥能为它签出一笔指向那个 Zcash 地址的提现。

调用方自己给出矛盾的组合只会伤到自己；真正的风险在"中继的信任方向"。

## 我为什么只到"合约侧无绑定"

`agents/utxo` 的实际派生逻辑（是按地址推账户，还是信任事件里的字段）我这一轮没有逐行读。所以我记录的是"合约不做绑定，绑定责任在链下"，**不断言链下实现有缺陷**。这一点在残余风险里明确写出，避免读者把 P3 读成"已确认可盗取"。

## 建议

- 在合约侧把两个字段绑定起来（用 Zcash 地址派生 NEAR 账户，而不是让调用方给）；或者
- 在链下中继里强制从 `nearAccount` 反推 `zcashAddress` 并比对事件字段，不一致就拒绝relay。

前者更彻底（把不变量放进链上），后者改动小。两条都可以，但不能两条都不做。
