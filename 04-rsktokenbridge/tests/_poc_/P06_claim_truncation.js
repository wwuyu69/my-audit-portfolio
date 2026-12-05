// P06 — 出金精度截断：不足一个最小可表示单位的金额被静默丢弃
// 轨道：_poc_（跑绿 = 证据成立）
// 前置：原始代币 8 位精度（换算除数 1e10）
// 预期：记账金额末尾的余数被整除截断，用户实收少于记账值，且 claimed 已置真
// 运行：hardhat test test/_poc_/P06_claim_truncation.js

const {
  BN, E18,
  deploySystem, deployToken, deposit, allowToken, federate, claimData, balanceOf, hashOf, FIXED_MODE,
} = require('../lib/system');

contract('P06 出金精度截断', (accounts) => {
  const [owner, federator, sender, receiver] = accounts;

  let bridge;
  let federation;
  let token;

  const DIVISOR = BN('10000000000'); // 10^(18-8)
  const DEPOSIT = BN('100');         // 桥内底仓（原始单位）
  const CLAIM_AMOUNT = DIVISOR.add(BN('7')); // 记账值 = 1e10 + 7
  const BLOCK_HASH = hashOf('f003b-block');
  const TX_HASH = hashOf('f003b-tx');
  const LOG_INDEX = 17;

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: [federator], required: 1 });
    bridge = sys.bridge;
    federation = sys.federation;

    token = await deployToken(owner, E18.mul(BN('100000')), 8);
    await allowToken(sys.allowTokens, token, owner);
    await token.transfer(sender, DEPOSIT, { from: owner });

    // 入金建立底仓，并使该代币在来源链视角下为 known
    await deposit(bridge, token, sender, receiver, DEPOSIT);

    await federate(federation, {
      federator,
      token: token.address,
      sender,
      receiver,
      amount: CLAIM_AMOUNT,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
      originChainId: 1,
      destinationChainId: 31337,
    });
  });

  it('记账值末尾余数被截断，claimed 仍置真', async () => {
    const cd = claimData({
      to: receiver,
      amount: CLAIM_AMOUNT,
      blockHash: BLOCK_HASH,
      transactionHash: TX_HASH,
      logIndex: LOG_INDEX,
    });

    let reverted = false;
    let reason = '';
    try {
      await bridge.claim(cd, { from: receiver });
    } catch (e) {
      reverted = true;
      reason = e.message;
    }

    const bal = await balanceOf(token, receiver);
    console.log('    记账值 =', CLAIM_AMOUNT.toString());
    console.log('    实收   =', bal.toString());
    console.log('    claim 结果 =', reverted ? '回滚' : '成功');

    if (FIXED_MODE) {
      console.log('    回滚信息 =', reason.split('\n')[0]);
      assert.ok(reverted, '修复后精度不足的记账值应被拒绝');
      assert.equal(bal.toString(), '0', '用户资产未被截断消耗');
      return;
    }

    assert.ok(!reverted, '基线应成功执行');
    assert.equal(bal.toString(), '1', '实收仅 1 个最小单位');
    const lost = CLAIM_AMOUNT.sub(BN('1').mul(DIVISOR));
    console.log('    被丢弃的记账余数 =', lost.toString());
    assert.equal(lost.toString(), '7', '余数 7 被静默丢弃');
  });
});
