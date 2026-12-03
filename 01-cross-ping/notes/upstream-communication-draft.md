# 上游沟通草稿 — 建议增加 SECURITY.md / 披露渠道

| 项 | 值 |
|---|---|
| 状态 | **未发送（Draft）** |
| 生成日期 | 2026-12-03 |
| 目标对象 | `gear-foundation/vara-eth-cross-ping`（上游维护者 / Gear Technologies） |
| 用途 | 仅作为"若决定联系上游时应说什么"的文本存档 |
| 是否含漏洞细节 | **否**。全文不包含任何发现、行号、复现步骤或修复代码 |
| 最终决定 | 综合评估后**暂不发送**，原因见文末「决策记录」 |

---

## 1. 拟议标题（二选一）

- `Add SECURITY.md / vulnerability disclosure channel`
- `docs: add security policy and private reporting contact`

## 2. 拟议正文

> Hi maintainers,
>
> Thanks for publishing this cross-chain ping example — it reads clearly and the separation between the Vara program, the relayer and the Ethereum receiver makes the flow easy to follow. It is a genuinely useful reference for teams starting on the Vara ↔ Ethereum bridge.
>
> I noticed the repository does not currently include a `SECURITY.md`, a security contact, or GitHub private vulnerability reporting. Since this repo is explicitly positioned as a starting point for "more advanced cross-chain applications (tokens, DeFi, NFT, etc.)", readers may copy the receiver contract into projects that handle value. A short security policy would help those readers know where to send a report instead of opening a public issue.
>
> A minimal `SECURITY.md` could cover:
>
> - a contact address or a link to GitHub's private vulnerability reporting;
> - scope: which parts are maintained here (contracts, relayer) and which are handled by the bridge protocol itself;
> - whether reports about *example/reference code* are welcome, and expected response times.
>
> I have no specific report to file at this time — this is a process suggestion only, and I am not asking you to change any code.
>
> Thanks for your time.

## 3. 拟议附注（如维护者回复询问细节时才会使用）

> 若维护者建立渠道并主动询问，可在其确认的范围内提供最小复现与修复建议；在此之前不主动附加任何技术细节。

## 4. 明确不放入本文本的内容

- 任何具体缺陷描述、文件路径或行号；
- 任何 PoC、复现步骤或测试代码；
- 任何修复补丁；
- 任何"这会导致 XX 后果"的影响推断。

## 5. 决策记录

| 时间 | 决策 |
|---|---|
| 2026-12-03 | 起草本文本，作为"发现 → 尝试建立披露渠道 → 公开"链条中的中间环节备选 |
| 2026-12-03 | 综合评估后**决定不发送**：该项目为公开练习/参考代码，无披露政策亦非拒绝披露；主动开 issue 会打扰维护者并可能被解读为对示例代码的过度要求。改为在本地证据包中留档本文本，并在 `disclosure_log.md` §2 记录该事实 |

> 说明：保留本文本的目的不是"以后再发"，而是让审查日志中的"未联系维护者"这一状态是**经过考虑的选择**，而非疏漏。任何读者都可以据此判断：审查者意识到该渠道缺失，并主动权衡过是否应当创建它。
