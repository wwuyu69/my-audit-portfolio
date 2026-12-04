# `_poc_` — 攻击复现轨道（现状预期 GREEN）

对应 [`scope.md`](../../00-m0/scope.md) 第 9 节的双轨约定。

## 语义

每个文件用**最小步骤**复现一条攻击面假设（`TM-xx`）。在未修复的基线上，攻击**预期成功（GREEN）**；修复后转 RED。

- 一条 GREEN 只证明"攻击路径可执行"，是否造成资金损失要在断言里量化，不能笼统写"存在风险"。

## 命名

```
POC-<TM 号>-<短名>.t.sol
例：POC-TM-05-queue-head-dos.t.sol
```

## 运行（独立于 `test/` 原有用例）

```powershell
forge test --match-path "test/_poc_/*" -vv
```

## 约束

- **只读 `src/`**：只复现，不修复；修复一律落 `src_fixed/`（M3）。
- 不修改 `test/` 下既有文件，不复用其攻击合约。
- 每个文件自带 `setUp()`，可单独运行；Mock 放本目录或 `test/mocks/`。

## 索引

| 文件 | 靶点 | 现状 |
|---|---|---|
| `POC-00-HARNESS-readiness.t.sol` | 轨道自检（非攻击面）：证明目录、依赖、Mock、金库初始化在本轨道内可跑通 | GREEN |
| `POC-TM-05-head-of-line-blocking.t.sol` | TM-05 头阻塞：①整批停摆且流动性闲置 ②入队后无逃生口 ③跨 25 天重复处理仍为 0 ④预留期无上界可封死唯一无许可恢复通道 | GREEN（4 例） |
| `POC-TM-04-13-surplus-laundering.t.sol` | TM-04 / TM-13：①盈余"支付"伪造费用（零流入）②TM-12→TM-04 闭环 NAV 三明治套利 ③盈余经 `protocolFeeBps` 变现为可提取协议费 | GREEN（3 例） |
| `POC-TM-03-dual-measure-wedge.t.sol` | TM-03：正常结算下 `NAV − 可提额度` 恒等于 `badDebtReserve`；①楔子不可兑现 ②最后离场者全额承担 ③楔子永久卡死队首赎回 | GREEN（3 例） |
| `POC-TM-06-pause-exceptions.t.sol` | TM-06 暂停例外：①路人可在全局暂停期解除路由（OPS 被拦）②`reservePaused` 同时锁死运营者的撤销权 ③紧急释放无视暂停继续写损 | GREEN（3 例） |
| `POC-TM-10-forced-enqueue.t.sol` | TM-10 强制入队：①入队即丧失即时退出权（流动性充裕也没用）②收款人可被重定向到发起者 ③可重复骚扰 | GREEN（3 例） |
