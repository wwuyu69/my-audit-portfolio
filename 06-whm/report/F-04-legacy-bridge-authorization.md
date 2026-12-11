# F-04 · 历史 bridge 授权未在迁移中撤销

**定级**：P2 — 未验证 — 未补丁（运维）

## 位置

- `migrations/envs/prod/basejump-base.env:44-52`
- `migrations/actions/basejump-landing/setAuthorizedBridge.ts:18-27`
- `contracts/src/basejump/BasejumpLanding.sol:149-151`（授权 setter，静默）

## 路径

env 文件写得很直白：

> The MRL-era XcmTransactor's Moonbeam MDA — that is what holds the authorization on the landing, not the transactor proxy. Revoke with `landing.setAuthorizedBridge(this, false)` in the same TC batch as the go-live call.
> — `migrations/envs/prod/basejump-base.env:44-47`

同一段还记了另一个被取代的直连源：`still armed (landingDest + EURC manager set) and deployer-owned`（`:48-52`）。

也就是说 land 池上存在一个**已退役组件**的全池支付授权（能力同 F-02），而撤权不是迁移步骤，是一次人工 TC 调用：

```
$ git grep setAuthorizedBridge -- migrations/definitions
(no output)
```

`migrations/actions/basejump-landing/setAuthorizedBridge.ts` 里有一个可被调用的动作文件，但没有任何 `definitions/*/NNN-*.ts` 引用它。所以仓库层面我能证明的是"存在一条要求人工撤权的路径"，不能证明"已经撤了"。

## 影响

如果没撤：F-02 的整池敞口从"将来某个被攻陷的 receiver"变成"一个已经退役、不再有结算来源的组件"。旧 XCM 路径已死，这条授权没有任何对应的资金来源，也就没有任何继续存在的理由。

## 我为什么把它定在 P2

能力已证实（授权模型如此），状态未验证（没有链上读数）。如果状态是"已撤"，这条降为 P3 的流程问题；如果没撤，它就是一条现成的整池敞口。

## 验证命令（未执行）

```bash
cast call <LANDING> "authorizedBridges(address)(bool)" <LEGACY_MDA>
```

我没有 RPC，所以标未验证，也不把它写成结论。

## 建议

把撤权从注释提升为迁移步骤：在 `basejump-base` 的 go-live 之前加一步 `NNN-revoke-legacy@landing.ts`，调用 `setAuthorizedBridge(<LEGACY_MDA>, false)` 并断言结果为 `false`。同时给这个 setter 加事件（见 F-08），否则撤权本身也不会留下链上痕迹。
