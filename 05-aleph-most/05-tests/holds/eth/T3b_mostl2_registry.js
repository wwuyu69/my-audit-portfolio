// [_holds_ / T3b] L2 桥的代币登记约束：未登记拒绝、已登记的 bazero 正常
// 期望：基线失败（INVARIANT-BROKEN）；修复态通过
const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");
const { AMOUNT, toBytes32, requestHash } = require("../../_poc_/eth/_setup");

describe("[HOLDS] T3b MostL2 代币登记约束", function () {
  it("未登记代币被拒，bazero 正常放行", async function () {
    const [deployer, guardian] = await ethers.getSigners();

    const WrappedToken = await ethers.getContractFactory("WrappedToken");
    const MostL2 = await ethers.getContractFactory("MostL2");

    // bazero 由 L2 桥铸造，初始化时即登记
    const bazero = await WrappedToken.deploy("Bridge Azero", "bazero", 12, ethers.ZeroAddress);
    await bazero.waitForDeployment();

    const most = await upgrades.deployProxy(
      MostL2,
      [[guardian.address], 1, deployer.address, deployer.address, await bazero.getAddress()],
      { initializer: "initialize", kind: "uups" },
    );
    await most.waitForDeployment();
    const mostAddress = await most.getAddress();
    await bazero.setMinterBurner(mostAddress);

    const rogue = await WrappedToken.deploy("Rogue Token", "ROGUE", 18, mostAddress);
    await rogue.waitForDeployment();
    const rogueAddress = await rogue.getAddress();

    await most.connect(deployer).unpause();

    const receiver = toBytes32(guardian.address);

    await expect(
      most
        .connect(guardian)
        .receiveRequest(
          requestHash(0n, toBytes32(rogueAddress), AMOUNT, receiver, 31n),
          0,
          toBytes32(rogueAddress),
          AMOUNT,
          receiver,
          31n,
        ),
    ).to.be.reverted;

    await expect(
      most
        .connect(guardian)
        .receiveRequest(
          requestHash(0n, toBytes32(await bazero.getAddress()), AMOUNT, receiver, 32n),
          0,
          toBytes32(await bazero.getAddress()),
          AMOUNT,
          receiver,
          32n,
        ),
    ).to.emit(most, "RequestProcessed");
    expect(await bazero.balanceOf(guardian.address)).to.equal(AMOUNT);
  });
});
