#!/usr/bin/env node
// [_holds_ / T2] 生产类网络必须使用多成员 + 阈值 >= 2 的委员会
// 用法：node test/_holds_/config/T2_production_threshold.js
//       CONFIG_ROOT=<备用配置根> node ...   （用于验证补丁后的配置）
// 期望：基线配置下失败（记录为 INVARIANT-BROKEN）；补丁配置下通过
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");

const ROOT = process.env.CONFIG_ROOT
  ? path.resolve(process.env.CONFIG_ROOT)
  : path.resolve(__dirname, "..", "..", "..");

const EVM_PRODUCTION = ["sepolia", "evm_testnet", "evm_mainnet", "mainnet"];
const AZERO_PRODUCTION = ["mainnet", "testnet", "l2_mainnet"];

function loadHardhatConfig(file) {
  const source = fs.readFileSync(file, "utf8");
  const sandbox = {
    module: { exports: {} },
    exports: {},
    require: () => ({}),
    process: {
      env: {
        // 仅为触发配置中的条件分支；取值为占位符，不代表任何真实凭据
        SEPOLIA_MNEMONIC: "PLACEHOLDER",
        EVM_TESTNET_KEY: "PLACEHOLDER",
        EVM_MAINNET_KEY: "PLACEHOLDER",
        ETHEREUM_PRIVATE_KEY: "PLACEHOLDER",
      },
    },
    console,
    __dirname: path.dirname(file),
    __filename: file,
  };
  vm.createContext(sandbox);
  vm.runInContext(source, sandbox, { filename: file, timeout: 5000 });
  return sandbox.module.exports;
}

function unique(arr) {
  return new Set(arr.map((x) => String(x).toLowerCase())).size;
}

const results = [];
function check(id, scope, ok, detail) {
  results.push({ id, scope, ok, detail });
}

// ---- EVM 侧 ----
const hardhatPath = path.join(ROOT, "eth", "hardhat.config.js");
if (!fs.existsSync(hardhatPath)) {
  check("EVM-CFG", "-", false, "hardhat.config.js 不存在");
} else {
  const cfg = loadHardhatConfig(hardhatPath);
  for (const net of EVM_PRODUCTION) {
    const dc = cfg.networks?.[net]?.deploymentConfig;
    if (!dc) {
      check(`EVM-${net}`, net, false, "缺少 deploymentConfig");
      continue;
    }
    const n = dc.guardianIds.length;
    const th = Number(dc.threshold);
    const distinct = unique(dc.guardianIds);
    const ok = n >= 3 && th >= 2 && th <= n && distinct === n;
    check(`EVM-${net}`, `guardians=${n} threshold=${th} distinct=${distinct}`, ok, ok ? "满足多签基线" : "成员数或阈值不足");
  }
}

// ---- AZERO 侧 ----
for (const net of AZERO_PRODUCTION) {
  const p = path.join(ROOT, "azero", "env", `${net}.json`);
  if (!fs.existsSync(p)) {
    check(`AZERO-${net}`, net, false, "环境文件不存在");
    continue;
  }
  const env = JSON.parse(fs.readFileSync(p, "utf8"));
  const n = (env.relayers || []).length;
  const th = Number(env.signature_threshold);
  const distinct = unique(env.relayers || []);
  const ok = n >= 3 && th >= 2 && th <= n && distinct === n && env.dev !== true;
  check(`AZERO-${net}`, `relayers=${n} threshold=${th} distinct=${distinct}`, ok, ok ? "满足多签基线" : "中继器数或阈值不足");
}

// ---- 输出 ----
const pad = (s, n) => String(s).padEnd(n, " ");
console.log("网络             │ 观测值                            │ 结果");
console.log("─────────────────┼───────────────────────────────────┼──────");
for (const r of results) {
  console.log(`${pad(r.id, 16)} │ ${pad(r.detail, 33)} │ ${r.ok ? "PASS" : "FAIL"}`);
}
const failed = results.filter((r) => !r.ok);
console.log("");
console.log(`合计 ${results.length} 项，通过 ${results.length - failed.length} 项，未通过 ${failed.length} 项`);
console.log(`配置根：${ROOT}`);
process.exit(failed.length === 0 ? 0 : 1);
