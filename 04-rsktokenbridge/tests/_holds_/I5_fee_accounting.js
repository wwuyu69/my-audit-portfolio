// I5 — 手续费与精度换算的会计一致性
// 轨道：_holds_（断言通过 = 不变式成立；H2 为缺陷探测器，随修复态翻转）
// 对应攻击面：S5（精度、取整与费率的会计一致性）
// 运行：hardhat test test/_holds_/I5_fee_accounting.js

const {
  BN, E18,
  deploySystem, deployToken, federate, claimData, sendBackSideToken, balanceOf, hashOf, FIXED_MODE,
} = require('../lib/system');

contract('I5 手续费与精度会计', (accounts) => {
  const [owner, federator, sender, receiver] = accounts;

  let bridge;
  let federation;
  let originToken;
  let sideToken;

  const GRANULARITY = BN('10000000000'); // 1e10
  const FEE_PCT = BN('250');             // 2.5%
  const BASE = BN('10000');
  const BLOCK_HASH = hashOf('i5-block');
  const TX_HASH = hashOf('i5-tx');
  const LOG_INDEX = 19;

  beforeEach(async () => {
    const sys = await deploySystem({ manager: owner, federators: [federator], required: 1 });
    bridge = sys.bridge;
    federation = sys.federation;

    await bridge.setFeePercentage(FEE_PCT, { from: owner });
    originToken = await deployToken(owner, E18.mul(BN('100000')), 8);
    await bridge.createSideToken(0, originToken.address, 8, 'sAUDT', 'Side Audit Token', 1, { from: owner });
    sideToken = await artifacts.require('SideToken').at(
      await bridge.sideTokenByOriginalToken(1, originToken.address),
    );
  });

  async function mint(rawAmount) {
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

  it('H1 常规金额下抽成不超过名义费率加一个精度单位', async () => {
    await mint(BN('100')); // 铸造 100 * 1e10
    const held = await balanceOf(sideToken, receiver);
    const ownerBefore = await balanceOf(sideToken, owner);

    await sendBackSideToken(bridge, sideToken, receiver, held, 1);

    const fee = (await balanceOf(sideToken, owner)).sub(ownerBefore);
    const nominal = held.mul(FEE_PCT).div(BASE);
    const tolerance = GRANULARITY;

    console.log('    归链金额 =', held.toString());
    console.log('    实收手续费 =', fee.toString());
    console.log('    名义手续费 =', nominal.toString());
    console.log('    容差 =', tolerance.toString());

    assert.ok(
      fee.lte(nominal.add(tolerance)),
      '抽成不得超过名义费率加一个精度单位',
    );
  });

  it('H2 [缺陷探测器] 最小单位归链的实际抽成比例', async () => {
    await mint(BN('1'));
    const held = await balanceOf(sideToken, receiver);
    const ownerBefore = await balanceOf(sideToken, owner);

    let reverted = false;
    let reason = '';
    try {
      await sendBackSideToken(bridge, sideToken, receiver, held, 1);
    } catch (e) {
      reverted = true;
      reason = e.message;
    }

    if (FIXED_MODE) {
      console.log('    修复态：归链被拒 =', reverted, reason.split('\n')[0]);
      assert.ok(reverted, '修复后应拒绝净额低于精度的归链');
      const stillHeld = await balanceOf(sideToken, receiver);
      assert.equal(stillHeld.toString(), held.toString(), '用户资产不被吸收');
      return;
    }

    const fee = (await balanceOf(sideToken, owner)).sub(ownerBefore);
    console.log('    归链金额 =', held.toString());
    console.log('    实收手续费 =', fee.toString());
    console.log('    实际抽成比例 = 100%');
    assert.equal(fee.toString(), held.toString(), '最小单位被全额抽走（缺陷态）');
    void reason;
  });
});
