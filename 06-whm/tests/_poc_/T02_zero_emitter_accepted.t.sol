// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {WithProxies} from "../_holds_/fixtures/Proxies.sol";

import {BasejumpLanding} from "src/basejump/BasejumpLanding.sol";
import {BasejumpReceiver} from "src/basejump/BasejumpReceiver.sol";
import {OracleReceiver} from "src/oracles/OracleReceiver.sol";
import {IBasejumpPayload} from "src/basejump/interfaces/IBasejumpPayload.sol";

import {MockWormhole, MockERC20, MockManagedOracle, DispatchRecorder} from "../_holds_/fixtures/Mocks.sol";

/// @title T02 · S-02 — an unbound source chain authorizes the zero emitter
/// @notice `MessageReceiver._onlyAuthorizedEmitter` compares `authorizedEmitters[chain]` to the
///         VAA's emitter with `!=`. Nothing was ever set for chain 999, so the mapping reads zero
///         and a VAA carrying `emitterAddress == bytes32(0)` matches it exactly.
/// @dev The two receivers below never call `setAuthorizedEmitter`. That is the point: this is the
///      state of a freshly deployed receiver, before the go-live step has run.
contract T02_ZeroEmitterAccepted is WithProxies {
    address internal constant DISPATCH = 0x0000000000000000000000000000000000000401;
    address internal constant RECIPIENT = address(0xA11CE);
    uint16 internal constant UNBOUND_CHAIN = 999;

    MockWormhole internal core;

    function setUp() public {
        core = new MockWormhole();
        core.setLocalChainId(73);
    }

    function test_POC_landing_pays_out_for_a_zero_emitter_message() public {
        MockERC20 sourceAsset = new MockERC20("EURC", "EURC", 6);
        MockERC20 destAsset = new MockERC20("USDC", "USDC", 6);

        BasejumpLanding landing = BasejumpLanding(_proxyFor(address(new BasejumpLanding())));
        landing.initialize();
        landing.setDestAsset(address(sourceAsset), address(destAsset));
        destAsset.mint(address(landing), 1000e6);

        BasejumpReceiver receiver = BasejumpReceiver(_proxyFor(address(new BasejumpReceiver())));
        receiver.initialize(address(core));
        receiver.setLanding(bytes32(uint256(uint160(address(landing)))));
        landing.setAuthorizedBridge(address(receiver), true);

        DispatchRecorder recorder = new DispatchRecorder();
        vm.etch(DISPATCH, address(recorder).code);

        // The chain was never bound: the mapping is zero, and so is the emitter.
        assertEq(receiver.authorizedEmitters(UNBOUND_CHAIN), bytes32(0), "POC precondition: unbound chain");

        bytes memory payload = abi.encode(
            IBasejumpPayload.TransferPayload({
                sourceAsset: address(sourceAsset),
                amount: 400e6,
                recipient: bytes32(uint256(uint160(RECIPIENT))),
                transferSequence: 3,
                data: ""
            })
        );
        core.setVerified(UNBOUND_CHAIN, bytes32(0), 3, uint32(block.timestamp), payload, keccak256(payload));

        receiver.receiveMessage(hex"00");

        assertEq(DispatchRecorder(DISPATCH).calls(), 1, "POC: the landing paid out");
        assertEq(landing.pendingTail(), 0, "POC: paid, not queued");
    }

    function test_POC_oracle_accepts_a_zero_emitter_price() public {
        OracleReceiver receiver = OracleReceiver(_proxyFor(address(new OracleReceiver())));
        receiver.initialize(address(core));

        MockManagedOracle managed = new MockManagedOracle();
        bytes32 assetId = bytes32(uint256(0xA55E7));
        receiver.setOracle(assetId, address(managed));

        assertEq(receiver.authorizedEmitters(UNBOUND_CHAIN), bytes32(0), "POC precondition: unbound chain");

        uint256 price = 2_000e18;
        bytes memory payload = abi.encode(uint8(1), assetId, price, uint64(block.timestamp));
        core.setVerified(UNBOUND_CHAIN, bytes32(0), 1, uint32(block.timestamp), payload, keccak256(payload));

        receiver.receiveMessage(hex"00");

        assertEq(managed.calls(), 1, "POC: the downstream oracle was written");
        assertEq(managed.lastPrice(), int256(price / 1e10), "POC: price scaled into the oracle");
    }

    /// @dev The same zero-emitter message on a chain that *is* bound is refused — so the defect is
    ///      the default, not a general hole in the mapping lookup.
    function test_POC_bound_chain_rejects_zero_emitter() public {
        OracleReceiver receiver = OracleReceiver(_proxyFor(address(new OracleReceiver())));
        receiver.initialize(address(core));
        receiver.setAuthorizedEmitter(UNBOUND_CHAIN, bytes32(uint256(uint160(address(0xE11)))));

        bytes memory payload = abi.encode(uint8(1), bytes32(uint256(0xA55E7)), uint256(2_000e18), uint64(block.timestamp));
        core.setVerified(UNBOUND_CHAIN, bytes32(0), 1, uint32(block.timestamp), payload, keccak256(payload));

        vm.expectRevert();
        receiver.receiveMessage(hex"00");
    }
}
