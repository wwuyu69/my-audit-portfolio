// [_holds_ / T3] 入站目标代币必须可识别（本地代币、已登记代币，或铸币权在本合约的 wrapped 代币）
// 期望：基线实现下本用例失败（INVARIANT-BROKEN）；打补丁后通过
const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");
const { AMOUNT, toBytes32, requestHash } = require("../../_poc_/eth/_setup");

describe("[HOLDS] T3 入站目标代币登记约束", function () {
  it("未登记代币的铸造请求必须被拒绝，已登记路径保持可用", async function () {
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

    const WrappedToken = await ethers.getContractFactory("WrappedToken");
    const rogue = await WrappedToken.deploy("Rogue Token", "ROGUE", 18, mostAddress);
    await rogue.waitForDeployment();
    const rogueAddress = await rogue.getAddress();

    const legit = await WrappedToken.deploy("Wrapped AZERO", "wAZERO", 12, mostAddress);
    await legit.waitForDeployment();
    const legitAddress = await legit.getAddress();

    await most.connect(deployer).unpause();
    // 登记接口在补丁版本中提供；基线版本不存在，因此这里做能力探测
    if (typeof most.setSupportedDestToken === "function") {
      await most.connect(deployer).setSupportedDestToken(legitAddress, true);
    }

    const receiver = toBytes32(guardian.address);

    // 未登记代币 -> 必须被拒绝
    await expect(
      most
        .connect(guardian)
        .receiveRequest(
          requestHash(0n, toBytes32(rogueAddress), AMOUNT, receiver, 1n),
          0,
          toBytes32(rogueAddress),
          AMOUNT,
          receiver,
          1n,
        ),
    ).to.be.reverted;

    // 合规代币 -> 正常铸造（修复不得误伤业务路径）
    await expect(
      most
        .connect(guardian)
        .receiveRequest(
          requestHash(0n, toBytes32(legitAddress), AMOUNT, receiver, 2n),
          0,
          toBytes32(legitAddress),
          AMOUNT,
          receiver,
          2n,
        ),
    ).to.emit(most, "RequestProcessed");
    expect(await legit.balanceOf(guardian.address)).to.equal(AMOUNT);
  });
});
