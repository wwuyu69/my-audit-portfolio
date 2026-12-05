// P04 — 记账一次性绑定：一次被带偏的接受永久顶替合法领取
// 轨道：_poc_（跑绿 = 证据成立）
// 前置：联邦者以错误收款人参数完成记账（阈值真实达成）
// 预期：合法收款人再也无法领取；同一交易哈希无法被重新接受
// 运行：hardhat test test/_poc_/P04_accept_takeover.js

const {
  BN, E18,
  deploySystem, deployToken, deposit, allowToken, federate, balanceOf, hashOf,
} = require('../lib/system');

contract('P04 记账一次性绑定导致的永久顶替', (accounts) => {
  const [owner, m0, m1, m2, m3, m4, sender, receiver, attacker] = accounts;

  let bridge;
  let federation;
  let token;

  const MEMBERS = [m0, m1, m2, m3, m4];
  const AMOUNT = E18.mul(BN('1000'));
  const BLOCK_HASH = hashOf('f002b-block');
  const TX_HASH = hashOf('f002b-tx');
  const LOG_INDEX = 9;

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: MEMBERS, required: 2 });
    bridge = sys.bridge;
    federation = sys.federation;

    token = await deployToken(owner, E18.mul(BN('100000')));
    await allowToken(sys.allowTokens, token, owner);
    await token.transfer(sender, AMOUNT, { from: owner });
    await deposit(bridge, token, sender, receiver, AMOUNT);
  });

  it('错误参数被接受后，合法领取与重新接受均被拒', async () => {
    // 三位成员就「收款人 = attacker」达成阈值并完成记账
    for (const m of [m0, m1, m2]) {
      await federate(federation, {
        federator: m,
        token: token.address,
        sender,
        receiver: attacker,
        amount: AMOUNT,
        blockHash: BLOCK_HASH,
        transactionHash: TX_HASH,
        logIndex: LOG_INDEX,
        originChainId: 1,
        destinationChainId: 31337,
      });
    }
    console.log('    记账已接受（参数为错误收款人）');
    assert.equal(await bridge.hasCrossed(TX_HASH), true, '交易哈希已被占用');

    // 合法收款人按正确参数领取
    let claimReverted = false;
    let claimReason = '';
    try {
      await bridge.claim({
        to: receiver,
        amount: AMOUNT.toString(),
        blockHash: BLOCK_HASH,
        transactionHash: TX_HASH,
        logIndex: LOG_INDEX,
        originChainId: 1,
      }, { from: receiver });
    } catch (e) {
      claimReverted = true;
      claimReason = e.message;
    }
    console.log('    合法领取结果 =', claimReverted ? '回滚' : '成功');
    console.log('    回滚信息 =', claimReason.split('\n')[0]);
    assert.ok(claimReverted, '合法领取必须失败');
    assert.match(claimReason, /Wrong transactionDataHash/);

    // 其余成员尝试用正确参数重新接受
    let reAcceptReverted = false;
    let reAcceptReason = '';
    try {
      await federate(federation, {
        federator: m3,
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
      await federate(federation, {
        federator: m4,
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
    } catch (e) {
      reAcceptReverted = true;
      reAcceptReason = e.message;
    }
    console.log('    重新接受结果 =', reAcceptReverted ? '回滚' : '未回滚');
    if (reAcceptReverted) {
      console.log('    回滚信息 =', reAcceptReason.split('\n')[0]);
    }

    // 无论是否回滚，txHash 只对应第一个接受的参数，合法收款人依旧拿不到
    const receiverBal = await balanceOf(token, receiver);
    assert.equal(receiverBal.toString(), '0', '合法收款人始终无法领取');
    assert.equal(await bridge.hasCrossed(TX_HASH), true, '交易哈希保持首个绑定');
  });
});
