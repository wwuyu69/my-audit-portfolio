// [_holds_ / T4] 下架交易对必须同步清理代币语义
// 不变量：removePair 之后，该代币不再被视为本地代币，也不在入站白名单内
// 期望：基线失败（removePair 只删 supportedPairs）；修复态通过
const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");
const { toBytes32 } = require("../../_poc_/eth/_setup");

describe("[HOLDS] T4 下架交易对的状态同步", function () {
  it("removePair 后 isLocalToken 与入站白名单同步清零", async function () {
    const [deployer, guardian] = await ethers.getSigners();

    const Most = await ethers.getContractFactory("Most");
    const most = await upgrades.deployProxy(
      Most,
      [[guardian.address], 1, deployer.address, ethers.ZeroAddress],
      { initializer: "initialize", kind: "uups" },
    );
    await most.waitForDeployment();

    const Token = await ethers.getContractFactory("Token");
    const token = await Token.deploy("1000000", "18", "Test", "TST");
    await token.waitForDeployment();
    const tokenBytes = toBytes32(await token.getAddress());

    // 合约初始化后处于 paused，可直接登记
    await most.connect(deployer).addPair(tokenBytes, ethers.ZeroHash, true);
    expect(await most.isLocalToken(await token.getAddress())).to.equal(true);

    await most.connect(deployer).removePair(tokenBytes);

    expect(await most.supportedPairs(tokenBytes)).to.equal(ethers.ZeroHash);
    expect(await most.isLocalToken(await token.getAddress())).to.equal(false);
    if (typeof most.supportedDestTokens === "function") {
      expect(await most.supportedDestTokens(await token.getAddress())).to.equal(false);
    }
  });
});
