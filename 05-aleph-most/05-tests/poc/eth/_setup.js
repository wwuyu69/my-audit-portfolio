// 双轨测试共用装配件（不含用例，仅提供部署工具）
// 说明：所有地址、金额均为本地测试构造值，不含任何真实密钥。
const { ethers, upgrades } = require("hardhat");

const AMOUNT = 1_000n * 10n ** 18n;

function toBytes32(addr) {
  return ethers.zeroPadValue(addr, 32);
}

// 部署 Most（单成员委员会）+ 一个桥控 wrapped 代币
// 若合约提供入站白名单接口（修复版本），则同时登记该代币，使正常路径可用
async function deploySingleGuardianBridge(guardian) {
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
  const wrapped = await WrappedToken.deploy("Wrapped AZERO", "wAZERO", 12, mostAddress);
  await wrapped.waitForDeployment();
  const wrappedAddress = await wrapped.getAddress();

  if (typeof most.setSupportedDestToken === "function") {
    await most.connect(deployer).setSupportedDestToken(wrappedAddress, true);
  }

  return { deployer, most, mostAddress, wrapped, wrappedAddress };
}

// 与合约内部一致的请求哈希：committeeId | destToken | amount | receiver | nonce，全部 32 字节
function requestHash(committeeId, destToken, amount, receiver, nonce) {
  return ethers.solidityPackedKeccak256(
    ["uint256", "bytes32", "uint256", "bytes32", "uint256"],
    [committeeId, destToken, amount, receiver, nonce],
  );
}

module.exports = { AMOUNT, toBytes32, deploySingleGuardianBridge, requestHash };
