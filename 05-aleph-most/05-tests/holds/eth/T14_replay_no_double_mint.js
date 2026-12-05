// [_holds_ / T14] 重放保护不变量：同一 requestHash 不得二次改变资产状态
// 期望：基线与补丁后均通过（这是"正常业务不报错"的基线证据）
const { expect } = require("chai");
const { ethers } = require("hardhat");
const { AMOUNT, toBytes32, deploySingleGuardianBridge, requestHash } = require("../../_poc_/eth/_setup");

describe("[HOLDS] T14 重放不产生二次铸造", function () {
  it("同一请求重复提交时总供应量只增加一次", async function () {
    const [, guardian] = await ethers.getSigners();
    const { deployer, most, wrapped, wrappedAddress } = await deploySingleGuardianBridge(guardian);
    await most.connect(deployer).unpause();

    const destToken = toBytes32(wrappedAddress);
    const receiver = toBytes32(guardian.address);
    const nonce = 11n;
    const hash = requestHash(0n, destToken, AMOUNT, receiver, nonce);

    await most.connect(guardian).receiveRequest(hash, 0, destToken, AMOUNT, receiver, nonce);
    expect(await wrapped.totalSupply()).to.equal(AMOUNT);

    // 第二次：早期返回，仅发事件
    await expect(most.connect(guardian).receiveRequest(hash, 0, destToken, AMOUNT, receiver, nonce))
      .to.emit(most, "ProcessedRequestSigned")
      .withArgs(hash, guardian.address);

    expect(await wrapped.totalSupply()).to.equal(AMOUNT);
    expect(await wrapped.balanceOf(guardian.address)).to.equal(AMOUNT);
  });
});
