// P05 — 手续费取整把余额整体并入费用，小额归链被 100% 抽走
// 轨道：_poc_（跑绿 = 证据成立）
// 前置：名义费率 2.5%；侧链代币 granularity = 1e10（对应原始 8 位精度）
// 预期：最小可表示单位归链时，Cross 金额为 0，全额进入手续费
// 运行：hardhat test test/_poc_/P05_fee_rounding_dust.js

const {
  BN, E18,
  deploySystem, deployToken, federate, claimData, sendBackSideToken, balanceOf, hashOf,
  CROSS_TOPIC, findRawLog, FIXED_MODE,
} = require('../lib/system');

contract('P05 手续费取整导致全额抽取', (accounts) => {
  const [owner, federator, sender, receiver] = accounts;

  let bridge;
  let federation;
  let originToken;
  let sideToken;
  let typeId;

  const GRANULARITY = BN('10000000000'); // 1e10
  const BLOCK_HASH = hashOf('f003-block');
  const TX_HASH = hashOf('f003-tx');
  const LOG_INDEX = 13;

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: [federator], required: 1 });
    bridge = sys.bridge;
    federation = sys.federation;

    // 名义费率 2.5%（250/10000）
    await bridge.setFeePercentage(250, { from: owner });

    // 原始代币：8 位精度
    originToken = await deployToken(owner, E18.mul(BN('100000')), 8);

    // 创建侧链代币：granularity = 10^(18-8) = 1e10
    await bridge.createSideToken(0, originToken.address, 8, 'sAUDT', 'Side Audit Token', 1, { from: owner });
    sideToken = await artifacts.require('SideToken').at(await bridge.sideTokenByOriginalToken(1, originToken.address));
    typeId = 0;
    void typeId;
  });

  async function mintSideToken(rawAmount) {
    // 从远端链入金 1 个最小单位，claim 时按 granularity 放大铸造
    await federate(federation, {
      federator,
      token: originToken.address,
      sender,
      receiver,
      amount: rawAmount,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
      originChainId: 1,
      destinationChainId: 31337,
    });
    await bridge.claim(claimData({
      to: receiver,
      amount: rawAmount,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
    }), { from: receiver });
  }

  it('最小单位归链：Cross 金额为 0，费用吞掉全部本金', async () => {
    await mintSideToken(BN('1'));
    const minted = await balanceOf(sideToken, receiver);
    console.log('    铸造到账 =', minted.toString(), '（granularity =', GRANULARITY.toString(), '）');
    assert.equal(minted.toString(), GRANULARITY.toString(), '按 granularity 放大铸造');

    const ownerBefore = await balanceOf(sideToken, owner);

    let reverted = false;
    let reason = '';
    let tx;
    try {
      tx = await sendBackSideToken(bridge, sideToken, receiver, GRANULARITY, 1);
    } catch (e) {
      reverted = true;
      reason = e.message;
    }

    if (FIXED_MODE) {
      console.log('    修复态：归链被拒 =', reverted);
      console.log('    回滚信息 =', reason.split('\n')[0]);
      assert.ok(reverted, '修复后净额低于精度时必须拒绝');
      const stillHeld = await balanceOf(sideToken, receiver);
      assert.equal(stillHeld.toString(), GRANULARITY.toString(), '用户资产不应被抽走');
      return;
    }

    assert.ok(tx, '基线应成功执行');
    const raw = findRawLog(tx.receipt, CROSS_TOPIC);
    const decoded = web3.eth.abi.decodeLog(
      [
        { type: 'address', name: '_from' },
        { type: 'uint256', name: '_originChainId' },
        { type: 'uint256', name: '_amount' },
        { type: 'bytes', name: '_userData' },
      ],
      raw.data,
      raw.topics.slice(1),
    );

    const ownerAfter = await balanceOf(sideToken, owner);
    const receiverAfter = await balanceOf(sideToken, receiver);
    const receivedFee = ownerAfter.sub(ownerBefore);

    console.log('    Cross._amount =', decoded._amount.toString());
    console.log('    进入手续费 =', receivedFee.toString());
    console.log('    用户剩余   =', receiverAfter.toString());

    assert.equal(decoded._amount.toString(), '0', '事件金额为 0');
    assert.equal(receivedFee.toString(), GRANULARITY.toString(), '全额进入手续费');
    assert.equal(receiverAfter.toString(), '0', '用户本金被完全吸收');
  });
});
