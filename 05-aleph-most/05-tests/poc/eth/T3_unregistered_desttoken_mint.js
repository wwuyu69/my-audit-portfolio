// [_poc_ / T3] 入站请求不校验目标代币是否已登记
// 攻击路径：委员会对任意已部署代币（其 minter 指向桥合约）发起 receiveRequest，走铸造分支
// 期望：基线实现下攻击成立（本用例通过）；打补丁后应被拒绝
const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");
const { AMOUNT, toBytes32, requestHash } = require("./_setup");

describe("[POC] T3 入站目标代币无登记约束", function () {
  it("未加入 supportedPairs 的代币同样可以被铸造", async function () {
    const [, guardian] = await ethers.getSigners();
    const [deployer] = await ethers.getSigners();

    const Most = await ethers.getContractFactory("Most");
    const most = await upgrades.deployProxy(
      Most,
      [[guardian.address], 1, deployer.address, ethers.ZeroAddress],
      { initializer: "initialize", kind: "uups" },
    );
    await most.waitForDeployment();
    const mostAddress = await most.getAddress();

    // 一个"从未登记"的代币：它把铸币权交给了桥合约，因此桥会照单全收
    const WrappedToken = await ethers.getContractFactory("WrappedToken");
    const rogue = await WrappedToken.deploy("Rogue Token", "ROGUE", 18, mostAddress);
    await rogue.waitForDeployment();
    const rogueAddress = await rogue.getAddress();

    await most.connect(deployer).unpause();

    // 前提：该代币不在任何交易对中，也未被标记为本地代币
    expect(await most.supportedPairs(toBytes32(rogueAddress))).to.equal(ethers.ZeroHash);
    expect(await most.isLocalToken(rogueAddress)).to.equal(false);

    const destToken = toBytes32(rogueAddress);
    const receiver = toBytes32(guardian.address);
    const nonce = 1n;
    const hash = requestHash(0n, destToken, AMOUNT, receiver, nonce);

    if (process.env.EXPECT_FIXED === "1") {
      // 修复态：未登记代币必须被拒绝
      await expect(
        most.connect(guardian).receiveRequest(hash, 0, destToken, AMOUNT, receiver, nonce),
      ).to.be.reverted;
      expect(await rogue.balanceOf(guardian.address)).to.equal(0n);
      return;
    }

    await expect(most.connect(guardian).receiveRequest(hash, 0, destToken, AMOUNT, receiver, nonce))
      .to.emit(most, "RequestProcessed");

    expect(await rogue.balanceOf(guardian.address)).to.equal(AMOUNT);
  });
});
