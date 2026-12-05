// I7 — 领取归属与资产守恒不变式
// 轨道：_holds_（断言通过 = 不变式成立；H4 为缺陷态探测器，当前成立，修复后应翻转）
// 对应攻击面：S7（领取归属与参数合法性）
// 运行：hardhat test test/_holds_/I7_claim_attribution.js

const {
  BN, E18,
  deploySystem, deployToken, deposit, allowToken, federate, claimData, balanceOf, hashOf, FIXED_MODE,
} = require('../lib/system');

contract('I7 领取归属与资产守恒', (accounts) => {
  const [owner, federator, sender, receiver] = accounts;

  let bridge;
  let federation;
  let token;

  const AMOUNT = E18.mul(BN('500'));
  const BLOCK_HASH = hashOf('holds-block-1');
  const TX_HASH = hashOf('holds-tx-1');
  const LOG_INDEX = 3;

  const cd = () => claimData({
    to: receiver,
    amount: AMOUNT,
    blockHash: BLOCK_HASH,
    transactionHash: TX_HASH,
    logIndex: LOG_INDEX,
  });

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: [federator], required: 1 });
    bridge = sys.bridge;
    federation = sys.federation;

    token = await deployToken(owner, E18.mul(BN('100000')));
    await allowToken(sys.allowTokens, token, owner);
    await token.transfer(sender, AMOUNT, { from: owner });

    await deposit(bridge, token, sender, receiver, AMOUNT);
    await federate(federation, {
      federator,
      token: token.address,
      sender,
      receiver,
      amount: AMOUNT,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
    });
  });

  // H1 托管充足：桥内余额覆盖未兑付额度
  it('H1 桥内余额覆盖已记账未兑付额度', async () => {
    const bridgeBal = await balanceOf(token, bridge.address);
    const dataHash = await bridge.transactionsDataHashes(TX_HASH);
    const claimed = await bridge.claimed(dataHash);

    assert.equal(claimed, false, '记账后领取前，claimed 应为假');
    assert.equal(bridgeBal.toString(), AMOUNT.toString(), '托管余额应等于应付额度');
  });

  // H2 防重成立：同一数据哈希不可二次领取
  it('H2 同一笔额度不可被领取两次', async () => {
    await bridge.claim(cd(), { from: receiver });

    let reverted = false;
    let reason = '';
    try {
      await bridge.claim(cd(), { from: receiver });
    } catch (e) {
      reverted = true;
      reason = e.message;
    }
    assert.ok(reverted, '第二次领取必须失败');
    assert.match(reason, /Already claimed/);

    const bridgeBal = await balanceOf(token, bridge.address);
    assert.equal(bridgeBal.toString(), '0', '托管已被这笔额度放空');
  });

  // H3 资产守恒：领取前后总量不变，且无手续费时桥不截留
  it('H3 领取前后系统内总量守恒', async () => {
    const s0 = await balanceOf(token, sender);
    const r0 = await balanceOf(token, receiver);
    const b0 = await balanceOf(token, bridge.address);
    const sum0 = s0.add(r0).add(b0);

    await bridge.claim(cd(), { from: receiver });

    const s1 = await balanceOf(token, sender);
    const r1 = await balanceOf(token, receiver);
    const b1 = await balanceOf(token, bridge.address);
    const sum1 = s1.add(r1).add(b1);

    console.log('    领取前  sender/receiver/bridge =', s0.toString(), r0.toString(), b0.toString());
    console.log('    领取后  sender/receiver/bridge =', s1.toString(), r1.toString(), b1.toString());

    assert.equal(sum1.toString(), sum0.toString(), '总量守恒（无手续费时不应有损耗）');
    assert.equal(r1.toString(), AMOUNT.toString(), '收款人应足额收到');
    assert.equal(b1.toString(), '0', '桥不应留存这笔额度');
  });

  // H4 缺陷态探测器：发送方 fallback 后，收款人余额为零
  // 当前断言通过 = 缺陷存在；一旦修复（额度归 to），本断言应翻转为「收款人足额」
  it('H4 [缺陷探测器] 发送方 fallback 后收款人未获分文', async () => {
    await bridge.claimFallback(cd(), { from: sender });

    const r = await balanceOf(token, receiver);
    const s = await balanceOf(token, sender);
    console.log('    收款人余额 =', r.toString());
    console.log('    发送方余额 =', s.toString());

    if (FIXED_MODE) {
      assert.equal(r.toString(), AMOUNT.toString(), '修复后收款人足额到账');
      assert.equal(s.toString(), '0', '发送方未获分文');
    } else {
      assert.equal(r.toString(), '0', '当前实现下收款人拿不到这笔额度（缺陷态）');
      assert.equal(s.toString(), AMOUNT.toString(), '额度被发送方全额取回');
    }
  });
});
