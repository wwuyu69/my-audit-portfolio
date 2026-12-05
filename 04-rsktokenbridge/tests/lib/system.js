// M2 测试夹具：在隔离工作区内装配被审系统（不经代理，直接部署实现并初始化）
// 说明：本文件位于审计区 test/lib 下，只被 _poc_ / _holds_ 的用例 require，不被 Hardhat 当作测试入口。
// 环境开关：AUDIT_FIXED=1 时用例按「已应用 src_fixed 补丁」的语义断言，用于合并后的回归验证。

const Bridge = artifacts.require('Bridge');
const Federation = artifacts.require('Federation');
const AllowTokensV1 = artifacts.require('AllowTokensV1');
const SideTokenFactory = artifacts.require('SideTokenFactory');
const SideTokenFactoryV1 = artifacts.require('SideTokenFactoryV1');
const MainToken = artifacts.require('MainToken');

const BN = web3.utils.toBN;
const E18 = BN('1000000000000000000');

const LOCAL_CHAIN_ID = 31337;
const REMOTE_CHAIN_ID = 1;
const BSC_CHAIN_ID = 97;

const ZERO_ADDRESS = '0x0000000000000000000000000000000000000000';
const ZERO_HASH = '0x0000000000000000000000000000000000000000000000000000000000000000';

const CROSS_TOPIC = web3.utils.keccak256('Cross(address,address,uint256,address,uint256,uint256,bytes)');
const CLAIMED_TOPIC = web3.utils.keccak256('Claimed(bytes32,address,address,address,uint256,bytes32,uint256,address,address,uint256,uint256,uint256)');

// Federation 存储布局（实测确认：51=owner, 52=bridge, 53=members.length, 54=required, 55=isMember, 56=votes, 57=processed）
const FEDERATION_VOTES_SLOT = 56;

const FIXED_MODE = process.env.AUDIT_FIXED === '1';

function hashOf(seed) {
  return web3.utils.keccak256(web3.utils.utf8ToHex(seed));
}

function findRawLog(receipt, topic0) {
  const logs = (receipt && receipt.rawLogs) || [];
  return logs.find((l) => l.topics && l.topics[0] === topic0);
}

function topicToAddress(topic) {
  return '0x' + topic.slice(-40);
}

function topicToUint(topic) {
  return BN(topic).toString();
}

/* ---------- 本地链底层操作 ---------- */

function rpc(method, params) {
  return new Promise((resolve, reject) => {
    web3.currentProvider.send(
      { jsonrpc: '2.0', id: Date.now(), method, params },
      (err, res) => {
        if (err) return reject(err);
        if (res && res.error) return reject(new Error(res.error.message));
        return resolve(res.result);
      },
    );
  });
}

function mapSlot(keyType, key, slot) {
  const encoded = web3.eth.abi.encodeParameters([keyType, 'uint256'], [key, slot]);
  return web3.utils.keccak256(encoded);
}

function toSlotHex(slotBigNumberLike) {
  // 槽位按 QUANTITY 传递：不能补零，否则部分实现会判定格式非法
  const v = BN(slotBigNumberLike.toString());
  return '0x' + v.toString(16);
}

async function writeStorage(address, slot, value) {
  const hex = typeof value === 'string' && value.startsWith('0x')
    ? value
    : '0x' + BN(value).toString(16).padStart(64, '0');
  await rpc('hardhat_setStorageAt', [address, toSlotHex(slot), hex]);
}

async function readStorage(address, slot) {
  return web3.eth.getStorageAt(address, slot);
}

/* ---------- 系统装配 ---------- */

const DEFAULT_TYPE = {
  description: 'default',
  limits: {
    min: '1',
    max: E18.mul(BN('1000000')).toString(),
    daily: E18.mul(BN('10000000')).toString(),
    mediumAmount: E18.mul(BN('1')).toString(),
    largeAmount: E18.mul(BN('10')).toString(),
  },
};

async function deployAllowTokens(manager, primary) {
  const allowTokens = await AllowTokensV1.new();
  await allowTokens.initialize(manager, primary, '0', '0', '0', [DEFAULT_TYPE]);
  return allowTokens;
}

/**
 * 装配系统。返回 { bridge, federation, allowTokens, factory }
 */
async function deploySystem(opts) {
  const manager = opts.manager;
  const federators = opts.federators;
  const required = opts.required;

  const allowTokens = await AllowTokensV1.new();
  const bridge = await Bridge.new();
  const federation = await Federation.new();
  const factory = await SideTokenFactory.new();

  await bridge.initialize(manager, federation.address, allowTokens.address, factory.address);
  await federation.initialize(federators, required, bridge.address, manager);
  await allowTokens.initialize(manager, bridge.address, '0', '0', '0', [DEFAULT_TYPE]);

  // 让工厂的 primary 指向桥，之后才能由桥创建侧链代币
  await factory.transferPrimary(bridge.address, { from: manager });

  return { bridge, federation, allowTokens, factory };
}

async function deployToken(holder, totalSupply, decimals) {
  const dec = decimals === undefined ? 18 : decimals;
  const token = await MainToken.new('Audit Token', 'AUDT', dec, totalSupply);
  return token;
}

async function allowToken(allowTokens, token, manager, typeId) {
  return allowTokens.setToken(token.address, typeId === undefined ? 0 : typeId, { from: manager });
}

/** 入金：approve + receiveTokensTo */
async function deposit(bridge, token, user, to, amount, destChainId) {
  await token.approve(bridge.address, amount, { from: user });
  return bridge.receiveTokensTo(
    destChainId === undefined ? REMOTE_CHAIN_ID : destChainId,
    token.address,
    to,
    amount,
    { from: user },
  );
}

/** ERC777 归链：把侧链代币发回桥，携带目标链 ID */
async function sendBackSideToken(bridge, sideToken, holder, amount, destChainId) {
  const userData = web3.eth.abi.encodeParameter('uint256', destChainId === undefined ? REMOTE_CHAIN_ID : destChainId);
  return sideToken.send(bridge.address, amount, userData, { from: holder });
}

/** 联邦者投票（本链为目标链）：达到阈值时自动调用 bridge.acceptTransfer */
async function federate(federation, opts) {
  return federation.voteTransaction(
    opts.token,
    opts.sender,
    opts.receiver,
    opts.amount,
    opts.blockHash,
    opts.transactionHash,
    opts.logIndex,
    opts.originChainId === undefined ? REMOTE_CHAIN_ID : opts.originChainId,
    opts.destinationChainId === undefined ? LOCAL_CHAIN_ID : opts.destinationChainId,
    { from: opts.federator },
  );
}

/**
 * 旧版（无链 ID）交易 ID：keccak256(abi.encodePacked(token, sender, receiver, amount, blockHash, txHash, logIndex))
 * 与 FederationV2.getTransactionId 的 7 参实现逐字节一致，即升级前写入 votes 的键。
 */
function legacyTransactionId(opts) {
  const addr = (a) => a.toLowerCase().replace(/^0x/, '');
  const u256 = (v) => BN(v).toString(16).padStart(64, '0');
  const u32 = (v) => BN(v).toString(16).padStart(8, '0');
  const packed = '0x'
    + addr(opts.token)
    + addr(opts.sender)
    + addr(opts.receiver)
    + u256(opts.amount)
    + opts.blockHash.replace(/^0x/, '')
    + opts.transactionHash.replace(/^0x/, '')
    + u32(opts.logIndex);
  return web3.utils.keccak256(packed);
}

/**
 * 写入一笔「旧版本遗留票」：直接落到 votes[legacyId][member]。
 * 用于忠实还原「升级前的票仍留在存储里」这一事实。
 */
async function seedLegacyVote(federation, legacyId, member) {
  const votesElement = mapSlot('bytes32', legacyId, FEDERATION_VOTES_SLOT);
  const memberSlot = mapSlot('address', member, votesElement);
  await writeStorage(federation.address, memberSlot, 1);
  const verified = await federation.votes(legacyId, member);
  return verified;
}

function claimData(opts) {
  return {
    to: opts.to,
    amount: web3.utils.isBN(opts.amount) ? opts.amount.toString() : opts.amount,
    blockHash: opts.blockHash,
    transactionHash: opts.transactionHash,
    logIndex: opts.logIndex,
    originChainId: opts.originChainId === undefined ? REMOTE_CHAIN_ID : opts.originChainId,
  };
}

async function balanceOf(token, account) {
  return BN(await token.balanceOf(account));
}

module.exports = {
  Bridge,
  Federation,
  AllowTokensV1,
  SideTokenFactoryV1,
  MainToken,
  BN,
  E18,
  LOCAL_CHAIN_ID,
  REMOTE_CHAIN_ID,
  BSC_CHAIN_ID,
  ZERO_ADDRESS,
  ZERO_HASH,
  FIXED_MODE,
  CROSS_TOPIC,
  CLAIMED_TOPIC,
  FEDERATION_VOTES_SLOT,
  hashOf,
  findRawLog,
  topicToAddress,
  topicToUint,
  rpc,
  mapSlot,
  writeStorage,
  readStorage,
  deployAllowTokens,
  deploySystem,
  deployToken,
  deposit,
  allowToken,
  sendBackSideToken,
  federate,
  legacyTransactionId,
  seedLegacyVote,
  claimData,
  balanceOf,
};
