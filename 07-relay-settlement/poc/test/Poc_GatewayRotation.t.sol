// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {TestBase} from "./TestBase.sol";
import {Vm} from "./Vm.sol";
import {RelayGatewayDepository} from "depository-evm/RelayGatewayDepository.sol";

/// Minimal USDC substitute: transfer / approve / transferFrom with no fee.
contract MockUSDC {
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        balanceOf[msg.sender] -= amount;
        balanceOf[to] += amount;
        return true;
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) allowance[from][msg.sender] = allowed - amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// Circle GatewayWallet stand-in. Credits the *named depositor*, which is the allocator
/// address at the moment of deposit — that is exactly the value the rotation does not update.
contract MockGatewayWallet {
    mapping(address => mapping(address => uint256)) public credits; // token => account => amount

    function depositFor(address token, address depositor, uint256 value) external {
        MockUSDC(token).transferFrom(msg.sender, address(this), value);
        credits[token][depositor] += value;
    }
}

/// M1 finding C3: rotating `allocator` does not migrate the Circle Gateway balance that was
/// credited to the previous allocator. The contract comment says so; this proves the state.
contract PocGatewayRotation is TestBase {
    RelayGatewayDepository internal dep;
    MockUSDC internal usdc;

    address internal constant GATEWAY_WALLET = 0x77777777Dcc4d5A8B6E418Fd04D8997ef11000eE;

    address internal oldAllocator = address(0xA110CA7E);
    address internal newAllocator = address(0xBEEFCAFE);
    address internal user = address(0xB0B);

    function setUp() public {
        // Circle's wallet address is a hardcoded constant, so the mock is etched onto it.
        MockGatewayWallet walletImpl = new MockGatewayWallet();
        vm.etch(GATEWAY_WALLET, address(walletImpl).code);

        usdc = new MockUSDC();
        dep = new RelayGatewayDepository(address(this), oldAllocator);
        dep.initializeUsdc(address(usdc));
        dep.setDepositsEnabled(true);

        usdc.mint(user, 1_000e6);
        vm.prank(user);
        usdc.approve(address(dep), type(uint256).max);
    }

    function _deposit(uint256 amount) internal {
        vm.prank(user);
        dep.depositErc20(user, address(usdc), amount, keccak256(abi.encode(amount, block.timestamp)));
    }

    function _credit(address account) internal view returns (uint256) {
        return MockGatewayWallet(GATEWAY_WALLET).credits(address(usdc), account);
    }

    /// Deposits before rotation stay credited to the old allocator forever.
    function test_rotationLeavesExistingCreditsBehind() public {
        _deposit(100e6);
        assertEq(_credit(oldAllocator), 100e6, "first deposit credited to the old allocator");

        dep.setAllocator(newAllocator);
        _deposit(50e6);

        assertEq(_credit(oldAllocator), 100e6, "old allocator keeps the earlier balance");
        assertEq(_credit(newAllocator), 50e6, "new allocator only sees post-rotation deposits");
        assertEq(usdc.balanceOf(address(dep)), 0, "depository holds nothing itself");
    }

    /// The rotation is also silent: no event marks the change of who owns future credits.
    function test_rotationEmitsNothing() public {
        vm.recordLogs();
        dep.setAllocator(newAllocator);
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 0, "allocator rotation is unobservable on-chain");
    }
}
