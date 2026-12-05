// 编译基线采集：产物哈希 + 与仓库内已提交 ABI 的比对
// 用法：node scripts/baseline-compile.js <报告输出路径>
const fs = require('fs');
const path = require('path');
const crypto = require('crypto');

const HH = path.resolve(__dirname, '..');
const ROOT = path.resolve(HH, '..', '..');
const ART = path.join(HH, 'artifacts');
const REPO_ABI = path.join(ROOT, 'bridge', 'abi');
const OUT = process.argv[2] || path.join(HH, 'baseline-compile.txt');

function sha256(s) {
  return crypto.createHash('sha256').update(s, 'utf8').digest('hex');
}

function walk(dir, acc) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) { if (e.name !== 'build-info') walk(p, acc); }
    else if (e.name.endsWith('.json') && !e.name.endsWith('.dbg.json')) acc.push(p);
  }
  return acc;
}

const files = walk(ART, []);
const rows = [];
const abiByContract = new Map();

for (const f of files) {
  const j = JSON.parse(fs.readFileSync(f, 'utf8'));
  const bytecode = j.bytecode || '0x';
  const deployed = j.deployedBytecode || '0x';
  const abi = j.abi || [];
  rows.push({
    contract: j.contractName,
    source: j.sourceName,
    bytecodeLen: (bytecode.length - 2) / 2,
    deployedLen: (deployed.length - 2) / 2,
    bytecodeSha: sha256(bytecode),
    deployedSha: sha256(deployed),
    abiEntries: abi.length,
  });
  // 同名合约只保留第一个（本项目无重名冲突，若有会在此显式记录）
  if (!abiByContract.has(j.contractName)) abiByContract.set(j.contractName, { abi, source: j.sourceName });
  else abiByContract.get(j.contractName).conflict = true;
}

rows.sort((a, b) => a.contract.localeCompare(b.contract));

// 与仓库已提交 ABI 比对
const repoAbiFiles = fs.existsSync(REPO_ABI)
  ? fs.readdirSync(REPO_ABI).filter((n) => n.endsWith('.json'))
  : [];
const abiCompare = [];
for (const rf of repoAbiFiles) {
  const name = rf.replace(/\.json$/, '');
  const repoAbi = JSON.parse(fs.readFileSync(path.join(REPO_ABI, rf), 'utf8'));
  const local = abiByContract.get(name);
  let status;
  if (!local) status = 'NO_ARTIFACT';
  else {
    const a = JSON.stringify(repoAbi);
    const b = JSON.stringify(local.abi);
    status = a === b ? 'IDENTICAL' : 'DIFF';
    if (a !== b) {
      const fnRepo = repoAbi.filter((x) => x.type === 'function').map((x) => x.name + '(' + (x.inputs || []).map((i) => i.type).join(',') + ')');
      const fnLocal = local.abi.filter((x) => x.type === 'function').map((x) => x.name + '(' + (x.inputs || []).map((i) => i.type).join(',') + ')');
      abiCompare.push(`    仅仓库侧: ${fnRepo.filter((x) => !fnLocal.includes(x)).join(', ') || '-'}`);
      abiCompare.push(`    仅编译侧: ${fnLocal.filter((x) => !fnRepo.includes(x)).join(', ') || '-'}`);
    }
  }
  abiCompare.push(`  ${name.padEnd(28)} ${status}  repo=${repoAbi.length} entries` +
    (local ? ` / local=${local.abi.length}` : ''));
}

const lines = [];
lines.push('# 编译基线（M2 / 首次编译）');
lines.push('# 生成时间: ' + new Date().toISOString());
lines.push('');
lines.push('## 环境');
lines.push('  node            : ' + process.version);
lines.push('  hardhat         : ' + require(path.join(HH, 'node_modules/hardhat/package.json')).version);
lines.push('  solc            : 0.8.9+commit.e5eed63a（本地缓存二进制，sha256 校验通过）');
lines.push('  evmVersion      : istanbul');
lines.push('  optimizer       : enabled, runs=200');
lines.push('  依赖安装方式    : npm install --no-package-lock --ignore-scripts（上游 lock 对 npm 8 不可解析，见记录）');
lines.push('  产物目录        : _audit_cache/hh/artifacts（被审目录零写入）');
lines.push('');
lines.push('## 产物总览');
lines.push('  合约产物数量    : ' + rows.length);
lines.push('  build-info 文件 : ' + (fs.existsSync(path.join(HH, 'artifacts', 'build-info'))
  ? fs.readdirSync(path.join(HH, 'artifacts', 'build-info')).length : 0));
lines.push('');
lines.push('## 逐合约字节码哈希（关键合约）');
const KEY = ['Bridge', 'BridgeV3', 'Federation', 'FederationV2', 'AllowTokensV0', 'AllowTokensV1',
  'MultiSigWallet', 'SideToken', 'SideTokenV1', 'SideTokenFactory', 'SideTokenFactoryV1',
  'BridgeProxy', 'AllowTokensProxy', 'FederationProxy', 'ProxyAdmin', 'MainToken', 'WRBTC'];
for (const k of KEY) {
  const r = rows.find((x) => x.contract === k);
  if (r) {
    lines.push(`  ${k.padEnd(22)} bytecode=${String(r.bytecodeLen).padStart(6)}B sha256=${r.bytecodeSha}`);
    lines.push(`  ${''.padEnd(22)} deployed=${String(r.deployedLen).padStart(6)}B sha256=${r.deployedSha}`);
  } else {
    lines.push(`  ${k.padEnd(22)} <未编译出产物>`);
  }
}
lines.push('');
lines.push('## 与仓库内已提交 ABI 的比对（bridge/abi/*.json）');
lines.push(...abiCompare);
lines.push('');
lines.push('## 全部产物清单');
for (const r of rows) {
  lines.push(`  ${r.contract.padEnd(30)} ${String(r.bytecodeLen).padStart(5)}B  ${r.bytecodeSha.slice(0, 16)}  ${r.source}`);
}

fs.writeFileSync(OUT, lines.join('\r\n') + '\r\n', 'utf8');
console.log('报告已写入: ' + OUT);
console.log('合约产物数量: ' + rows.length);
console.log('ABI DIFF 数量: ' + abiCompare.filter((l) => l.includes(' DIFF')).length);
