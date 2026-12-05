// P03 — 旧版遗留票可跨链上下文复用（3-of-5 只凭 1 张新票即执行）
// 轨道：_poc_（跑绿 = 证据成立）
// 前置：5 名联邦者 / required=2（有效阈值 3）；存储中存在 2 张无链 ID 的旧票
// 预期：第 3 张「新票」直接促成执行，实际投票数低于阈值
// 运行：hardhat test test/_poc_/P03_legacy_vote_reuse.js

const {
  BN, E18,
  deploySystem, deployToken, deposit, allowToken, federate, legacyTransactionId, seedLegacyVote,
  balanceOf, hashOf, FIXED_MODE,
} = require('../lib/system');

contract('P03 旧版票跨链上下文复用', (accounts) => {
  const [owner, m0, m1, m2, m3, m4, sender, receiver] = accounts;

  let bridge;
  let federation;
  let token;

  const MEMBERS = [m0, m1, m2, m3, m4];
  const AMOUNT = E18.mul(BN('1000'));
  const BLOCK_HASH = hashOf('f002-block');
  const TX_HASH = hashOf('f002-tx');
  const LOG_INDEX = 7;

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: MEMBERS, required: 2 });
    bridge = sys.bridge;
    federation = sys.federation;

    token = await deployToken(owner, E18.mul(BN('100000')));
    await allowToken(sys.allowTokens, token, owner);
    await token.transfer(sender, AMOUNT, { from: owner });

    // 入金使该代币在来源链视角下为 known（后续 acceptTransfer 的必要条件）
    await deposit(bridge, token, sender, receiver, AMOUNT);
  });

  it('两张无链 ID 的旧票 + 一张新票即触发执行', async () => {
    const legacyId = legacyTransactionId({
      token: token.address,
      sender,
      receiver,
      amount: AMOUNT,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
    });

    // 忠实还原「升级前写入的票仍留在存储中」
    const seeded0 = await seedLegacyVote(federation, legacyId, m0);
    const seeded1 = await seedLegacyVote(federation, legacyId, m1);
    console.log('    旧票写入校验 m0/m1 =', seeded0, seeded1);

    let executed = false;
    let reason = '';
    try {
      await federate(federation, {
        federator: m2,
        token: token.address,
        sender,
        receiver,
        amount: AMOUNT,
        blockHash: BLOCK_HASH,
        transactionHash: TX_HASH,
        logIndex: LOG_INDEX,
        originChainId: 1,
        destinationChainId: 31337,
      });
      executed = true;
    } catch (e) {
      reason = e.message;
    }

    const crossed = await bridge.hasCrossed(TX_HASH);
    console.log('    本轮真实投票数 = 1（阈值 3）');
    console.log('    是否执行 acceptTransfer =', executed && crossed);
    console.log('    bridge.hasCrossed =', crossed);

    if (FIXED_MODE) {
      assert.equal(crossed, false, '修复后旧票不再计入，单票不得越过阈值');
      console.log('    修复态：执行被拦截');
    } else {
      assert.equal(executed, true, '基线应有执行');
      assert.equal(crossed, true, '基线应完成记账');

      // 记账成立即可领取，说明阈值被实质性绕过
      const cd = {
        to: receiver,
        amount: AMOUNT.toString(),
        blockHash: BLOCK_HASH,
        transactionHash: TX_HASH,
        logIndex: LOG_INDEX,
        originChainId: 1,
      };
      await bridge.claim(cd, { from: receiver });
      const bal = await balanceOf(token, receiver);
      console.log('    收款人已领取 =', bal.toString());
      assert.equal(bal.toString(), AMOUNT.toString(), '额度已可被领取，阈值绕过具备实际后果');
    }
    void reason;
  });
});
