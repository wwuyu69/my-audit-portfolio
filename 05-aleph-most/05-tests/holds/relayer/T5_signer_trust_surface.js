#!/usr/bin/env node
// [_holds_ / T5] 签名服务的信任边界静态核验
// 说明：本项不启动进程（本地无 vsock 运行时），以源码结构断言替代运行态验证，
//       结论标注为 STATIC-CONFIRMED，运行态验证列入 M4 前置条件。
const fs = require("node:fs");
const path = require("node:path");

const ROOT = path.resolve(__dirname, "..", "..", "..");
const read = (rel) => fs.readFileSync(path.join(ROOT, rel), "utf8");

const results = [];
const push = (id, desc, ok, detail) => results.push({ id, desc, ok, detail });

// 1) 监听侧：绑定任意 CID，accept 后直接 spawn，无对端身份校验
const signer = read("relayer/signer/src/main.rs");
push(
  "T5-1",
  "signer 绑定 VMADDR_CID_ANY（接受任意来源）",
  /VMADDR_CID_ANY/.test(signer),
  "relayer/signer/src/main.rs",
);
const acceptBlock = signer.slice(signer.indexOf("async fn accept_one"), signer.indexOf("async fn accept_loop"));
push(
  "T5-2",
  "accept 后未做对端身份/白名单校验",
  /accept\(\)\.await/.test(acceptBlock) && !/allow|whitelist|peer_addr|expected_cid/i.test(acceptBlock),
  "accept_one 内无 CID 白名单比较",
);

// 2) 命令处理：无 payload 内容校验，chain_id 由请求方写入
push(
  "T5-3",
  "chain_id 由请求方指定（非本地配置）",
  /SignEthTx[\s\S]{0,400}set_chain_id/.test(signer) || /set_chain_id\(chain_id\)/.test(signer),
  "signer/src/main.rs SignEthTx 分支",
);
push(
  "T5-4",
  "签名前未校验目标合约/金额/委员会",
  !/expected_contract|validate_request|check_target/.test(signer),
  "handle 逻辑仅按命令分支签名",
);

// 3) 客户端：无独立验签，仅回显比对
const client = read("relayer/signer_client/src/lib.rs");
push(
  "T5-5",
  "客户端不独立验签，仅比对回显字段",
  !/recover|verify_signature|ecrecover/.test(client),
  "signer_client/src/lib.rs",
);

// 4) 密钥来源与日志面
const relayerMain = read("relayer/relayer/src/main.rs");
push(
  "T5-6",
  "dev 模式将私钥 hex 写入 info 级日志",
  /info![\s\S]{0,200}private|private_key[\s\S]{0,80}info!/.test(relayerMain) ||
    /dev.*private.*log|to_string\(\).*info!/i.test(relayerMain),
  "relayer/src/main.rs dev 分支",
);
push(
  "T5-7",
  "存在硬编码 dev 助记词常量",
  /const DEV_MNEMONIC/.test(relayerMain),
  "relayer/src/main.rs:54",
);

const failed = results.filter((r) => !r.ok);
const pad = (s, n) => String(s).padEnd(n, " ");
console.log("[T5] 签名服务信任边界静态核验");
console.log("编号   │ 断言                                        │ 结果");
console.log("───────┼─────────────────────────────────────────────┼──────");
for (const r of results) {
  console.log(`${pad(r.id, 6)} │ ${pad(r.desc.slice(0, 43), 43)} │ ${r.ok ? "命中" : "未命中"}`);
}
console.log("");
console.log(`合计 ${results.length} 项，命中 ${results.length - failed.length} 项，未命中 ${failed.length} 项`);
console.log("结论：命中表示该风险点在代码中确实存在（静态证据）。");
process.exit(failed.length === 0 ? 0 : 1);
