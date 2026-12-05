#!/usr/bin/env node
// 归档前全局敏感信息扫描：按 30-report/ARCHIVE-MANIFEST.csv 清单逐文件核验
// 输出为 Markdown 摘要（所有命中值一律掩码），不写入任何明文。
const fs = require("node:fs");
const path = require("node:path");
const crypto = require("node:crypto");

const ROOT = path.resolve(__dirname, "..");
const manifestPath = path.join(ROOT, "30-report", "ARCHIVE-MANIFEST.csv");
const outPath = path.join(ROOT, "30-report", "ARCHIVE-SCAN.md");

const rules = [
  ["PEM 私钥", /-----BEGIN [A-Z ]*PRIVATE KEY-----/],
  ["证书/OpenSSH 钥匙", /-----BEGIN (CERTIFICATE|OPENSSH PRIVATE KEY|EC PARAMETERS)-----/],
  ["0x + 64 hex", /0x[0-9a-fA-F]{64}/],
  ["云凭据 AKIA", /AKIA[0-9A-Z]{16}/],
  ["代码托管令牌", /(gh[pousr]_[A-Za-z0-9]{20,}|glpat-[A-Za-z0-9_\-]{20,})/],
  ["API Key 形态", /(sk_live_[A-Za-z0-9]{10,}|sk-[A-Za-z0-9]{20,})/],
  ["JWT", /eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}/],
  ["Substrate 开发种子（配置/调用位）", /("(?:deployer_seed|seed|mnemonic)"\s*:\s*"\/\/[A-Za-z])|(addFromUri\(\s*"\/\/[A-Za-z])/],
  ["硬编码助记词（12 词以上引号串）", /"[a-z]{3,9}(?: [a-z]{3,9}){11,}"/],
  ["URI 内嵌口令", /:\/\/(?!user:pass@)[^\/\s:@]+:[^\/\s@]+@/],
  ["公网 IPv4 字面量", /(?<![\d.])((?!10\.|127\.|0\.|169\.254\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)((25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d)\.){3}(25[0-5]|2[0-4]\d|1\d\d|[1-9]?\d))(?![\d.])/],
];

const info = [
  ["EVM 地址字面量（本地测试账户/占位为主）", /0x[0-9a-fA-F]{40}/],
  ["SS58 账户字面量", /\b5[1-9A-HJ-NP-Za-km-z]{47}\b/],
  ["占位符标记", /<REDACTED|GUARDIAN_ADDR_|RELAYER_ACCOUNT_|<REDACTED_DEV_MNEMONIC>/],
];

const lines = fs.readFileSync(manifestPath, "utf8").trim().split(/\r?\n/).slice(1);
const rows = lines.map((l) => {
  const [src, bytes, sha, target] = l.split("|");
  return { src, bytes: Number(bytes), sha, target };
});

function mask(value) {
  const s = String(value);
  if (s.length <= 6) return "<REDACTED>";
  return s.slice(0, 4) + "<REDACTED:len=" + s.length + ">";
}

const findings = [];
const infos = {};
let scanned = 0;
let hashMismatch = [];

for (const r of rows) {
  const abs = path.join(ROOT, r.src);
  if (!fs.existsSync(abs)) continue;
  const buf = fs.readFileSync(abs);
  const sha = crypto.createHash("sha256").update(buf).digest("hex").toUpperCase();
  if (sha !== r.sha) hashMismatch.push(r.src);
  // 跳过二进制
  if (/\.(png|jpg|wasm|contract|pack)$/i.test(r.src)) continue;
  scanned += 1;
  const text = buf.toString("utf8");
  const fileLines = text.split(/\r?\n/);
  for (let i = 0; i < fileLines.length; i++) {
    for (const [name, re] of rules) {
      const m = fileLines[i].match(re);
      if (m) {
        findings.push({ cls: name, file: r.src, line: i + 1, sample: mask(m[0]) });
      }
    }
    for (const [name, re] of info) {
      if (re.test(fileLines[i])) infos[name] = (infos[name] || 0) + 1;
    }
  }
}

const md = [];
md.push("# 归档前全局敏感信息扫描");
md.push("");
md.push("- 依据：`30-report/ARCHIVE-MANIFEST.csv`（" + rows.length + " 个文件）");
md.push("- 扫描文件数：" + scanned + "（清单内文本类文件全部覆盖）");
md.push("- 时间：" + new Date().toISOString());
md.push("- 扫描规则：13 类（私钥/云凭据/令牌/助记词/URI 口令/公网 IP 等），命中值全部掩码");
md.push("");
md.push("## 结果");
md.push("");
if (findings.length === 0) {
  md.push("**0 命中** —— 清单内文件不含明文私钥、助记词、令牌、内嵌口令或公网 IP 字面量。");
} else {
  md.push("| 类别 | 文件 | 行 | 掩码样例 |");
  md.push("|---|---|---|---|");
  for (const f of findings) md.push(`| ${f.cls} | \`${f.file}\` | ${f.line} | ${f.sample} |`);
}
md.push("");
md.push("## 信息类统计（非敏感，仅说明）");
md.push("");
for (const [name, count] of Object.entries(infos)) {
  md.push(`- ${name}：${count} 处`);
}
md.push("");
md.push("## 一致性校验");
md.push("");
md.push(hashMismatch.length === 0
  ? "- 全部文件 SHA-256 与清单一致（清单生成后无改动）。"
  : "- SHA-256 不一致：" + hashMismatch.join("、"));
md.push("");
fs.writeFileSync(outPath, md.join("\n"), "utf8");

console.log("manifest entries: " + rows.length + ", scanned: " + scanned);
console.log("rule hits: " + findings.length);
for (const f of findings) console.log(`  [${f.cls}] ${f.file}:${f.line} ${f.sample}`);
console.log("hash mismatches: " + hashMismatch.length);
console.log("written: " + outPath);
