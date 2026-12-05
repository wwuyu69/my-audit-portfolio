// [_holds_ / T1] 委员会轮换后，历史 committeeId 必须失效
// 不变量：只有当前 committeeId 的成员可以推进请求
// 期望：基线实现下本用例失败（记录为 INVARIANT-BROKEN）；打补丁后通过
const { expect } = require("chai");
const { ethers } = require("hardhat");
const { AMOUNT, toBytes32, deploySingleGuardianBridge, requestHash } = require("../../_poc_/eth/_setup");

describe("[HOLDS] T1 旧委员会放行权已撤销", function () {
  it("离任成员以历史 committeeId 提交时必须被拒绝", async function () {
    const [, guardianA, guardianB] = await ethers.getSigners();
    const { deployer, most, wrappedAddress } = await deploySingleGuardianBridge(guardianA);

    await most.connect(deployer).setCommittee([guardianB.address], 1);
    await most.connect(deployer).unpause();

    const destToken = toBytes32(wrappedAddress);
    const receiver = toBytes32(guardianA.address);
    const nonce = 7n;
    const hash = requestHash(0n, destToken, AMOUNT, receiver, nonce);

    // 核心断言：离任成员不得推进请求
    await expect(
      most.connect(guardianA).receiveRequest(hash, 0, destToken, AMOUNT, receiver, nonce),
    ).to.be.reverted;

    // 修复不得误伤正常路径：当前委员会成员仍可放行
    const hashCurrent = requestHash(1n, destToken, AMOUNT, receiver, 9n);
    await expect(
      most.connect(guardianB).receiveRequest(hashCurrent, 1, destToken, AMOUNT, receiver, 9n),
    ).to.emit(most, "RequestProcessed");
  });
});
