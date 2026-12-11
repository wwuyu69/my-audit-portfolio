// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {WithProxies} from "./fixtures/Proxies.sol";

import {MessageReceiver} from "src/MessageReceiver.sol";
import {HollarBaseVault} from "src/psm/HollarBaseVault.sol";
import {HollarBaseFacilitator} from "src/psm/HollarBaseFacilitator.sol";
import {IHollarBaseVault} from "src/psm/interfaces/IHollarBaseVault.sol";
import {IHollarBaseFacilitator} from "src/psm/interfaces/IHollarBaseFacilitator.sol";

import {MockWormhole, MockERC20, MockGhoToken} from "./fixtures/Mocks.sol";

/// @title T02 · S-02 — the PSM already refuses the zero emitter, and says why in its own comments
/// @notice `HollarBaseVault` and `HollarBaseFacilitator` both guard the mapping default with an
///         `emitterFrozen` flag plus a chain pin. Same VAA shape as `_poc_/T02`, opposite outcome.
/// @dev The expected selector differs between the two runs: on the baseline the refusal comes from
///      the PSM's own `EmitterNotSet`; with the base-class patch it comes from `NotAuthorizedEmitter`
///      one frame earlier. Both are refusals, so the assertion accepts either and records which.
contract T02_ZeroEmitterRejectedByPsm is WithProxies {
    uint16 internal constant UNBOUND_CHAIN = 999;
    uint16 internal constant BASE_CHAIN = 30;
    uint16 internal constant HYDRATION_CHAIN = 73;

    address internal constant ADMIN = address(0xAD);
    address internal constant GUARDIAN = address(0x61D);
    address internal constant TREASURER = address(0x7EA);

    bytes32 internal constant ZERO_EMITTER = bytes32(0);

    function test_HOLDS_vault_refills_nothing_for_a_zero_emitter_message() public {
        MockWormhole core = new MockWormhole();
        core.setLocalChainId(BASE_CHAIN);

        MockERC20 usdc = new MockERC20("USDC", "USDC", 6);
        MockERC20 aUsdc = new MockERC20("aUSDC", "aUSDC", 6);

        HollarBaseVault vault = HollarBaseVault(_proxyFor(address(new HollarBaseVault())));
        vault.initializeVault(
            IHollarBaseVault.VaultInit({
                wormhole: address(core),
                usdc: address(usdc),
                aUsdc: address(aUsdc),
                addressesProvider: address(0xBEEF),
                hydrationChainId: HYDRATION_CHAIN,
                minUsdcPrice: 99_000_000,
                admin: ADMIN,
                guardian: GUARDIAN,
                treasurer: TREASURER
            })
        );

        bytes memory payload = abi.encode(uint8(2), bytes32(uint256(uint160(address(0xB0B)))), uint256(1e6), bytes32(0));
        core.setVerified(UNBOUND_CHAIN, ZERO_EMITTER, 1, uint32(block.timestamp), payload, keccak256(payload));

        (bool ok, bytes memory ret) = address(vault).call(abi.encodeWithSignature("receiveMessage(bytes)", hex"00"));

        assertFalse(ok, "HOLDS: the vault must refuse a zero-emitter message");
        bytes4 sel = _selector(ret);
        emit log_named_bytes("vault refusal selector", abi.encodePacked(sel));
        assertTrue(
            sel == IHollarBaseVault.EmitterNotSet.selector || sel == MessageReceiver.NotAuthorizedEmitter.selector,
            "HOLDS: refusal must be the emitter guard, not something downstream"
        );
    }

    function test_HOLDS_facilitator_mints_nothing_for_a_zero_emitter_message() public {
        MockWormhole core = new MockWormhole();
        core.setLocalChainId(HYDRATION_CHAIN);

        MockGhoToken hollar = new MockGhoToken();

        HollarBaseFacilitator facilitator = HollarBaseFacilitator(_proxyFor(address(new HollarBaseFacilitator())));
        facilitator.initializeFacilitator(address(core), address(hollar), 6, BASE_CHAIN, ADMIN, GUARDIAN);

        bytes memory payload = abi.encode(uint8(1), bytes32(uint256(uint160(address(0xB0B)))), uint256(1e6), bytes32(0));
        core.setVerified(UNBOUND_CHAIN, ZERO_EMITTER, 1, uint32(block.timestamp), payload, keccak256(payload));

        (bool ok, bytes memory ret) =
            address(facilitator).call(abi.encodeWithSignature("receiveMessage(bytes)", hex"00"));

        assertFalse(ok, "HOLDS: the facilitator must refuse a zero-emitter message");
        bytes4 sel = _selector(ret);
        emit log_named_bytes("facilitator refusal selector", abi.encodePacked(sel));
        assertTrue(
            sel == IHollarBaseFacilitator.EmitterNotSet.selector || sel == MessageReceiver.NotAuthorizedEmitter.selector,
            "HOLDS: refusal must be the emitter guard, not something downstream"
        );
        assertEq(hollar.totalSupply(), 0, "HOLDS: nothing minted");
    }

    /// @dev The guard the PSM puts in front of the mapping is not "chain pinned" alone: before the
    ///      emitter is bound it refuses *everything*, which is what closes the deployment window.
    function test_HOLDS_vault_refuses_before_the_emitter_is_bound() public {
        MockWormhole core = new MockWormhole();
        core.setLocalChainId(BASE_CHAIN);

        HollarBaseVault vault = HollarBaseVault(_proxyFor(address(new HollarBaseVault())));
        vault.initializeVault(
            IHollarBaseVault.VaultInit({
                wormhole: address(core),
                usdc: address(new MockERC20("USDC", "USDC", 6)),
                aUsdc: address(new MockERC20("aUSDC", "aUSDC", 6)),
                addressesProvider: address(0xBEEF),
                hydrationChainId: HYDRATION_CHAIN,
                minUsdcPrice: 99_000_000,
                admin: ADMIN,
                guardian: GUARDIAN,
                treasurer: TREASURER
            })
        );

        // A *correct* emitter on the *correct* chain is still refused while unbound.
        bytes memory payload = abi.encode(uint8(2), bytes32(uint256(uint160(address(0xB0B)))), uint256(1e6), bytes32(0));
        core.setVerified(HYDRATION_CHAIN, bytes32(uint256(uint160(address(0xE11)))), 1, uint32(block.timestamp), payload, keccak256(payload));

        (bool ok, bytes memory ret) = address(vault).call(abi.encodeWithSignature("receiveMessage(bytes)", hex"00"));
        assertFalse(ok, "HOLDS: unbound vault refuses every emitter");
        assertEq(_selector(ret), MessageReceiver.NotAuthorizedEmitter.selector, "HOLDS: the mapping refuses a correct emitter on an unbound vault");
    }

    function _selector(bytes memory ret) internal pure returns (bytes4 sel) {
        if (ret.length < 4) return bytes4(0);
        assembly {
            sel := mload(add(ret, 0x20))
        }
    }
}
