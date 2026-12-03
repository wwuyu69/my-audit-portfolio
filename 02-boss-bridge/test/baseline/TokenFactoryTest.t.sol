// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { Test } from "forge-std/Test.sol";

import { TokenFactory } from "../../src/TokenFactory.sol";
import { L1Token } from "../../src/L1Token.sol";

/// @notice 上游 `test/TokenFactoryTest.t.sol` 的逐条移植，import 指向基线 `src/`。
contract TokenFactoryTest is Test {
    TokenFactory tokenFactory;
    address owner = makeAddr("owner");

    function setUp() public {
        vm.prank(owner);
        tokenFactory = new TokenFactory();
    }

    function testAddToken() public {
        vm.prank(owner);
        address tokenAddress = tokenFactory.deployToken("TEST", type(L1Token).creationCode);
        assertEq(tokenFactory.getTokenAddressFromSymbol("TEST"), tokenAddress);
    }
}
