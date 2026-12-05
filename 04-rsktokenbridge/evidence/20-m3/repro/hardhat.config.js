// 隔离编译工作区配置
// 目的：源码只读引用 bridge/contracts；产物（artifacts/cache）全部落在 _audit_cache/hh 内，
//       使被审目录 bridge/ 在整个审计周期内零写入。
// 注意：Hardhat 要求 sources 位于 project root 之下，因此 root 指向项目根，
//       仅把 artifacts/cache 重定向到审计区。
const path = require('path');
const AUDIT_ROOT = path.resolve(__dirname, '..', '..');

require('@nomiclabs/hardhat-web3');
require('@nomiclabs/hardhat-truffle5');
require('@thinkanddev/hardhat-erc1820-rsk');

module.exports = {
  solidity: {
    version: '0.8.9',
    settings: {
      evmVersion: 'istanbul',
      optimizer: { enabled: true, runs: 200 },
    },
  },
  paths: {
    root: AUDIT_ROOT,
    sources: path.join(AUDIT_ROOT, 'bridge', 'contracts'),
    tests: path.join(AUDIT_ROOT, 'test'),
    cache: path.join(__dirname, 'cache'),
    artifacts: path.join(__dirname, 'artifacts'),
  },
  networks: {
    hardhat: {
      chainId: 31337,
      blockGasLimit: 6800000,
      gasPrice: 60000000,
      hardfork: 'istanbul',
      allowUnlimitedContractSize: false,
    },
  },
  mocha: {
    timeout: 180000,
  },
};
