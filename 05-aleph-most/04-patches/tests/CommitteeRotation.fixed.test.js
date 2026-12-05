// 修复态回归用例：委员会轮换后的权限语义
// 背景：仓库自带的 eth/test/Most.js "Committee rotation" 用例断言"离任成员仍可投票"，
//       与 ink! 侧实现（委员会映射整体替换）及安全预期冲突，属把缺陷写成期望。
// 本文件给出修正后的期望，供 M4 替换原用例。
const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");

const AMOUNT = 1_000n * 10n ** 18n;
const toBytes32 = (a) => ethers.zeroPadValue(a, 32);
const hashOf = (cid, token, amount, receiver, nonce) =>
  ethers.solidityPackedKeccak256(
    ["uint256", "bytes32", "uint256", "bytes32", "uint256"],
    [cid, token, amount, receiver, nonce],
  );

describe("[REGRESSION] 委员会轮换语义", function () {
  it("轮换后：旧成员被拒绝，新成员可放行", async function () {
    const signers = await ethers.getSigners();
    const [deployer, oldGuardian, newGuardian] = signers;

    const Most = await ethers.getContractFactory("Most");
    const most = await upgrades.deployProxy(
      Most,
      [[oldGuardian.address], 1, deployer.address, ethers.ZeroAddress],
      { initializer: "initialize", kind: "uups" },
    );
    await most.waitForDeployment();

    const WrappedToken = await ethers.getContractFactory("WrappedToken");
    const wrapped = await WrappedToken.deploy("Wrapped AZERO", "wAZERO", 12, await most.getAddress());
    await wrapped.waitForDeployment();
    const token = toBytes32(await wrapped.getAddress());

    await most.connect(deployer).setCommittee([newGuardian.address], 1);
    await most.connect(deployer).unpause();
    if (typeof most.setSupportedDestToken === "function") {
      await most.connect(deployer).setSupportedDestToken(await wrapped.getAddress(), true);
    }

    const receiver = toBytes32(oldGuardian.address);

    await expect(
      most
        .connect(oldGuardian)
        .receiveRequest(hashOf(0n, token, AMOUNT, receiver, 1n), 0, token, AMOUNT, receiver, 1n),
    ).to.be.reverted;

    await expect(
      most
        .connect(newGuardian)
        .receiveRequest(hashOf(1n, token, AMOUNT, receiver, 2n), 1, token, AMOUNT, receiver, 2n),
    ).to.emit(most, "RequestProcessed");

    expect(await wrapped.balanceOf(oldGuardian.address)).to.equal(AMOUNT);
  });
});
