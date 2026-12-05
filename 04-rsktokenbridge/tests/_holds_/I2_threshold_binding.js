// I2 — 执行必须由绑定到该交易与其链上下文的阈值票触发
// 轨道：_holds_（断言通过 = 不变式成立；H2 为缺陷探测器，修复后断言方向随开关翻转）
// 对应攻击面：S1 / S2（跨链消息伪造与验证者投票）
// 运行：hardhat test test/_holds_/I2_threshold_binding.js

const {
  BN, E18,
  deploySystem, deployToken, deposit, allowToken, federate, legacyTransactionId, seedLegacyVote,
  hashOf, FIXED_MODE,
} = require('../lib/system');

contract('I2 执行必须由绑定链上下文的阈值票触发', (accounts) => {
  const [owner, m0, m1, m2, m3, m4, sender, receiver] = accounts;
  const MEMBERS = [m0, m1, m2, m3, m4];

  let bridge;
  let federation;
  let token;

  const AMOUNT = E18.mul(BN('100'));
  const BLOCK_HASH = hashOf('i2-block');
  const TX_HASH = hashOf('i2-tx');
  const LOG_INDEX = 11;

  const vote = (federator, txHash) => federate(federation, {
    federator,
    token: token.address,
    sender,
    receiver,
    amount: AMOUNT,
    blockHash: BLOCK_HASH,
    transactionHash: txHash,
    logIndex: LOG_INDEX,
    originChainId: 1,
    destinationChainId: 31337,
  });

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: MEMBERS, required: 2 });
    bridge = sys.bridge;
    federation = sys.federation;

    token = await deployToken(owner, E18.mul(BN('100000')));
    await allowToken(sys.allowTokens, token, owner);
    await token.transfer(sender, AMOUNT, { from: owner });
    await deposit(bridge, token, sender, receiver, AMOUNT);
  });

  it('H1 单张新票不足以执行（阈值 3）', async () => {
    await vote(m0, TX_HASH);
    assert.equal(await bridge.hasCrossed(TX_HASH), false, '1 票不得执行');
  });

  it('H2 [缺陷探测器] 旧票与新票混合时的有效票数', async () => {
    const legacyId = legacyTransactionId({
      token: token.address,
      sender,
      receiver,
      amount: AMOUNT,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
    });
    await seedLegacyVote(federation, legacyId, m0);
    await seedLegacyVote(federation, legacyId, m1);

    await vote(m2, TX_HASH);
    const crossed = await bridge.hasCrossed(TX_HASH);
    console.log('    旧票 2 + 新票 1 → 是否执行 =', crossed);
    console.log('    期望（基线）= true / 期望（修复态）= false');

    assert.equal(crossed, !FIXED_MODE, '执行结果应与当前模式一致');
  });

  it('H3 三张全新票可正常执行（对照组）', async () => {
    await vote(m0, TX_HASH);
    await vote(m1, TX_HASH);
    assert.equal(await bridge.hasCrossed(TX_HASH), false, '2 票仍不足');
    await vote(m2, TX_HASH);
    assert.equal(await bridge.hasCrossed(TX_HASH), true, '3 票应执行');
  });
});
