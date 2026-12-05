// P02 — 零地址收款人的入金可被接受但永不可领取
// 轨道：_poc_（基线跑绿 = 违反态成立；修复态自动切换为「入金被拒」断言）
// 运行：hardhat test test/_poc_/P02_zero_receiver_lock.js

const {
  BN, E18, ZERO_ADDRESS,
  deploySystem, deployToken, deposit, allowToken, federate, claimData, balanceOf, hashOf,
  CROSS_TOPIC, findRawLog, topicToAddress, topicToUint, FIXED_MODE,
} = require('../lib/system');

contract('P02 零地址入金导致资产永久停滞', (accounts) => {
  const [owner, federator, sender] = accounts;

  let bridge;
  let federation;
  let token;

  const AMOUNT = E18.mul(BN('100'));
  const BLOCK_HASH = hashOf('origin-block-zero');
  const TX_HASH = hashOf('origin-tx-zero');
  const LOG_INDEX = 2;

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: [federator], required: 1 });
    bridge = sys.bridge;
    federation = sys.federation;

    token = await deployToken(owner, E18.mul(BN('100000')));
    await allowToken(sys.allowTokens, token, owner);
    await token.transfer(sender, AMOUNT, { from: owner });
  });

  it(FIXED_MODE ? '修复态：零地址入金被直接拒绝' : '入金侧不校验 to，事件照常发出', async () => {
    if (FIXED_MODE) {
      let reverted = false;
      let reason = '';
      try {
        await deposit(bridge, token, sender, ZERO_ADDRESS, AMOUNT);
      } catch (e) {
        reverted = true;
        reason = e.message;
      }
      console.log('    入金结果 =', reverted ? '回滚' : '成功');
      console.log('    回滚信息 =', reason.split('\n')[0]);
      assert.ok(reverted, '零地址入金必须被拒绝');
      assert.match(reason, /Null To/);

      const held = await balanceOf(token, bridge.address);
      assert.equal(held.toString(), '0', '桥内不应沉淀任何资产');
      return;
    }

    const tx = await deposit(bridge, token, sender, ZERO_ADDRESS, AMOUNT);
    const raw = findRawLog(tx.receipt, CROSS_TOPIC);
    assert.ok(raw, '应产生 Cross 事件');

    const tokenTopic = topicToAddress(raw.topics[1]);
    const toTopic = topicToAddress(raw.topics[2]);
    const destChainTopic = topicToUint(raw.topics[3]);

    console.log('    Cross._to                 =', toTopic);
    console.log('    Cross._destinationChainId =', destChainTopic);

    assert.equal(tokenTopic.toLowerCase(), token.address.toLowerCase(), '代币地址应符合预期');
    assert.equal(toTopic.toLowerCase(), ZERO_ADDRESS.toLowerCase(), '零地址被原样写入事件');
    assert.equal(destChainTopic, '1', '目标链 ID 符合入金参数');

    const held = await balanceOf(token, bridge.address);
    assert.equal(held.toString(), AMOUNT.toString(), '资产已进入桥内');
  });

  it(FIXED_MODE ? '修复态：资产不会滞留（对照组）' : '记账阶段因 to 为零被拒，且资产无法退回', async () => {
    if (FIXED_MODE) {
      let reverted = false;
      try {
        await deposit(bridge, token, sender, ZERO_ADDRESS, AMOUNT);
      } catch (e) {
        reverted = true;
      }
      assert.ok(reverted, '入金已在上一步被拒');
      const senderBal = await balanceOf(token, sender);
      assert.equal(senderBal.toString(), AMOUNT.toString(), '用户资产保持在原账户');
      return;
    }

    await deposit(bridge, token, sender, ZERO_ADDRESS, AMOUNT);

    let reverted = false;
    let reason = '';
    try {
      await federate(federation, {
        federator,
        token: token.address,
        sender,
        receiver: ZERO_ADDRESS,
        amount: AMOUNT,
        blockHash: BLOCK_HASH,
        transactionHash: TX_HASH,
        logIndex: LOG_INDEX,
      });
    } catch (e) {
      reverted = true;
      reason = e.message;
    }
    console.log('    联邦者投票结果 =', reverted ? '回滚' : '成功');
    console.log('    回滚信息 =', reason.split('\n')[0]);
    assert.ok(reverted, 'acceptTransfer 应因零地址而回滚');
    assert.match(reason, /Null To/);

    const cd = claimData({
      to: ZERO_ADDRESS,
      amount: AMOUNT,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
    });

    let claimReverted = false;
    let claimReason = '';
    try {
      await bridge.claim(cd, { from: sender });
    } catch (e) {
      claimReverted = true;
      claimReason = e.message;
    }
    console.log('    claim 结果 =', claimReverted ? '回滚' : '成功');
    assert.ok(claimReverted, '不应存在领取路径');
    assert.match(claimReason, /Tx not crossed/);

    const held = await balanceOf(token, bridge.address);
    console.log('    桥内余额（停滞） =', held.toString());
    assert.equal(held.toString(), AMOUNT.toString(), '资产仍锁在桥内，无任何出口');
  });
});
