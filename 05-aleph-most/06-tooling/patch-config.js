// 一次性配置改写工具（v2）：按 `config.networks.<net> = {` 定位区块，精确替换委员会数组与阈值
// 仅改写 src_fixed 下的补丁副本，不触碰仓库原文件。
const fs = require("node:fs");
const path = require("node:path");

const file = path.resolve(__dirname, "..", "src_fixed", "config", "eth", "hardhat.config.js");
let src = fs.readFileSync(file, "utf8");

const networks = ["sepolia", "evm_testnet", "evm_mainnet", "mainnet"];
const inner = `
        // 占位补丁：上线前替换为真实守护者地址
        "GUARDIAN_ADDR_1",
        "GUARDIAN_ADDR_2",
        "GUARDIAN_ADDR_3",
      `;

function patchBlock(text, net) {
  const anchor = `config.networks.${net} = {`;
  const start = text.indexOf(anchor);
  if (start < 0) return { text, ok: false, reason: "anchor missing" };

  // 区块结束：下一个 "config.networks." 或文件尾
  const nextAnchor = text.indexOf("config.networks.", start + anchor.length);
  const end = nextAnchor < 0 ? text.length : nextAnchor;
  let block = text.slice(start, end);

  const openIdx = block.indexOf("guardianIds: [");
  const closeIdx = block.indexOf("],", openIdx);
  if (openIdx < 0 || closeIdx < 0) return { text, ok: false, reason: "guardianIds block missing" };

  block = block.slice(0, openIdx + "guardianIds: [".length) + inner + block.slice(closeIdx);

  const thrRe = /threshold:[\s\S]{0,200}?(?:parseInt\([^)]*\)|\d+),/;
  if (!thrRe.test(block)) return { text, ok: false, reason: "threshold missing" };
  block = block.replace(thrRe, "threshold: 2,");

  return { text: text.slice(0, start) + block + text.slice(end), ok: true };
}

let ok = 0;
for (const net of networks) {
  const r = patchBlock(src, net);
  if (r.ok) {
    src = r.text;
    ok += 1;
    console.log(`patched: ${net}`);
  } else {
    console.log(`skip ${net}: ${r.reason}`);
  }
}
fs.writeFileSync(file, src, "utf8");
console.log(`total patched: ${ok}/${networks.length}`);
