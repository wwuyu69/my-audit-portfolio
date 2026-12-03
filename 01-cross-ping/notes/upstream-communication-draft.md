# 上游沟通草稿 — 建议补充 SECURITY.md

| 项 | 值 |
|---|---|
| 状态 | 未发送 |
| 日期 | 2026-12-03 |
| 对象 | `gear-foundation/vara-eth-cross-ping` 维护者 |
| 用途 | 如果决定联系上游，准备说什么 |
| 是否含漏洞细节 | 不含。全文没有发现、行号、复现步骤或补丁 |

---

## 拟议标题

`docs: add a security policy / private reporting contact`

## 拟议正文

> Hi maintainers,
>
> I've been going through this ping example and it's a clean reference for the Vara ↔ Ethereum flow — the split between the Vara program, the relayer and the Ethereum receiver makes it easy to follow.
>
> One thing I noticed: there's no `SECURITY.md` and no private reporting channel. The repo is positioned as a starting point for apps that handle tokens or NFTs, so people will likely copy the receiver into projects where value is at stake. A short policy would give them somewhere to send a report instead of opening a public issue.
>
> Something minimal would do:
>
> - a contact, or a link to GitHub's private vulnerability reporting;
> - what's maintained here (contracts, relayer) vs. what the bridge protocol handles;
> - whether reports about reference code are welcome, and how fast you normally reply.
>
> I don't have a report to file right now. This is only a process suggestion, and I'm not asking for any code change.
>
> Thanks.

## 如果对方回复了

只在他们建立的渠道里、按他们确认的范围提供最小复现和修复建议。在此之前不加任何技术细节。

## 刻意不写进去的东西

- 具体缺陷、文件路径、行号
- PoC、复现步骤、测试代码
- 修复补丁
- "这会导致什么后果"之类的推断

## 为什么最后没发

起草之后我权衡了一下：这是公开的示例代码，项目没有拒绝披露，只是没设渠道。主动开 issue 会打扰维护者，也容易被当成对示例代码提要求。于是决定不发，把草稿留在本地，并把这个决定记进 `disclosure_log.md` 的 §2。

留这份草稿的意义不在于"以后再发"，而在于让"没有联系维护者"这个状态看起来是**想过之后的决定**，而不是疏忽。
