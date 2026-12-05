// [_poc_ / T3b] L2 桥（MostL2）的 override 绕过入站代币守卫
// 攻击路径：委员会对未登记代币发起 receiveRequest，MostL2 走 mint 分支
// 期望：基线实现下攻击成立；修复态（EXPECT_FIXED=1）应被拒绝
const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");
const { AMOUNT, toBytes32, requestHash } = require("./_setup");

describe("[POC] T3b MostL2 入站代币无登记约束", function () {
  it("未登记代币可经 L2 桥被铸造", async function () {
    const [deployer, guardian] = await ethers.getSigners();

    const MostL2 = await ethers.getContractFactory("MostL2");
    const most = await upgrades.deployProxy(
      MostL2,
      [[guardian.address], 1, deployer.address, deployer.address, ethers.ZeroAddress],
      { initializer: "initialize", kind: "uups" },
    );
    await most.waitForDeployment();
    const mostAddress = await most.getAddress();

    const WrappedToken = await ethers.getContractFactory("WrappedToken");
    const rogue = await WrappedToken.deploy("Rogue Token", "ROGUE", 18, mostAddress);
    await rogue.waitForDeployment();
    const rogueAddress = await rogue.getAddress();

    await most.connect(deployer).unpause();

    const destToken = toBytes32(rogueAddress);
    const receiver = toBytes32(guardian.address);
    const nonce = 21n;
    const hash = requestHash(0n, destToken, AMOUNT, receiver, nonce);

    if (process.env.EXPECT_FIXED === "1") {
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
