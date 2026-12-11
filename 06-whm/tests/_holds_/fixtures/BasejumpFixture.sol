// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {WithProxies} from "./Proxies.sol";

import {BasejumpLanding} from "src/basejump/BasejumpLanding.sol";
import {BasejumpReceiver} from "src/basejump/BasejumpReceiver.sol";
import {IBasejumpPayload} from "src/basejump/interfaces/IBasejumpPayload.sol";
import {MessageReceiver} from "src/MessageReceiver.sol";

import {MockWormhole, MockERC20, MockNttManager, DispatchRecorder} from "./Mocks.sol";

/// @notice One Basejump corridor, deployed once per test and never touched by the test framework
///         again. Both tracks (poc / holds) build on this so their parameters cannot drift apart.
/// @dev The landing pays through the `0x…0401` dispatch precompile. A mock recorder is etched at
///      that address, which is how "the payout was issued" becomes observable: no ERC20 leaves the
///      pool in a real deployment either, the precompile does the moving.
abstract contract BasejumpFixture is WithProxies {
    address internal constant DISPATCH = 0x0000000000000000000000000000000000000401;
    address internal constant RECIPIENT = address(0xA11CE);
    /// @dev Six decimals, like the USDC and EURC corridors.
    uint8 internal constant DECIMALS = 6;
    /// @dev What the pool holds and what the fast path claims.
    uint256 internal constant POOL_SEED = 1000e6;
    uint256 internal constant PAYOUT = 500e6;
    /// @dev Source chain wormhole id used by every case (Base).
    uint16 internal constant SOURCE_CHAIN = 30;

    MockWormhole internal core;
    MockERC20 internal sourceAsset;
    MockERC20 internal destAsset;
    BasejumpLanding internal landing;
    BasejumpReceiver internal receiver;
    MockNttManager internal manager;

    bytes32 internal emitterWord;

    function _deployCorridor() internal {
        core = new MockWormhole();
        core.setLocalChainId(73); // Hydration is the receiving chain
        sourceAsset = new MockERC20("EURC", "EURC", DECIMALS);
        destAsset = new MockERC20("USDC", "USDC", DECIMALS);

        landing = BasejumpLanding(_proxyFor(address(new BasejumpLanding())));
        landing.initialize();
        landing.setDestAsset(address(sourceAsset), address(destAsset));
        destAsset.mint(address(landing), POOL_SEED);

        receiver = BasejumpReceiver(_proxyFor(address(new BasejumpReceiver())));
        receiver.initialize(address(core));
        receiver.setLanding(bytes32(uint256(uint160(address(landing)))));
        landing.setAuthorizedBridge(address(receiver), true);

        manager = new MockNttManager(address(sourceAsset));

        emitterWord = bytes32(uint256(uint160(address(0xE11))));

        // The corridor's own go-live step: bind the source chain to this emitter. Everything the
        // tests exercise happens *after* this, so a refusal can only come from the settlement
        // logic, not from an unbound chain.
        receiver.setAuthorizedEmitter(SOURCE_CHAIN, emitterWord);

        // Settlement-proof configuration. Absent on the baseline — the low-level calls simply fail
        // there, and the poc run records what that means.
        _try(address(receiver), abi.encodeWithSignature("setNttManager(address)", address(manager)));
        _try(address(receiver), abi.encodeWithSignature("setPayoutDecimals(uint8)", DECIMALS));
        manager.setExecuted(true);

        DispatchRecorder recorder = new DispatchRecorder();
        vm.etch(DISPATCH, address(recorder).code);
    }

    // ─── Message builders ───────────────────────────────────────

    /// @dev Arms the mock core with the fast-path VAA the receiver will parse. salt_ changes the
    ///         VAA hash without changing the payload, which is how a test reaches past the base
    ///         class's replay guard to the settlement logic underneath.
    function _armFastPath(uint16 chainId_, bytes32 emitter_, uint64 transferSequence_, uint256 amount_)
        internal
        returns (bytes memory)
    {
        return _armFastPath(chainId_, emitter_, transferSequence_, amount_, bytes32(0));
    }

    function _armFastPath(
        uint16 chainId_,
        bytes32 emitter_,
        uint64 transferSequence_,
        uint256 amount_,
        bytes32 salt_
    ) internal returns (bytes memory) {
        bytes memory payload = abi.encode(
            IBasejumpPayload.TransferPayload({
                sourceAsset: address(sourceAsset),
                amount: amount_,
                recipient: bytes32(uint256(uint160(RECIPIENT))),
                transferSequence: transferSequence_,
                data: ""
            })
        );
        core.setVerified(chainId_, emitter_, 10, uint32(block.timestamp), payload, keccak256(abi.encode(payload, salt_)));
        return hex"00";
    }

    /// @dev The NTT settlement VAA, as the transceiver would carry it: the manager message wrapped
    ///      in the transceiver payload `NttPayload.transferOf` reads.
    /// @param decimals_ NTT's trimming precision — `min(8, srcDp, dstDp)`, so 6 for a 6-decimals
    ///        token and never 8 unless both sides carry 18.
    function _settlementPayload(uint64 sequence_, uint64 amount_, uint8 decimals_, address to_)
        internal
        pure
        returns (bytes memory)
    {
        bytes memory managerMessage = abi.encodePacked(
            bytes32(uint256(sequence_)), // id
            bytes32(0), // sender
            uint16(79), // transfer payload length: 4 + 1 + 8 + 32 + 32 + 2
            bytes4(0x994E5454), // NTT prefix
            decimals_, // precision of `amount`
            uint64(amount_), // amount
            bytes32(0), // sourceToken
            bytes32(uint256(uint160(to_))), // to
            uint16(73) // toChain
        );
        return abi.encodePacked(
            bytes4(0x9945FF10), // transceiver prefix
            bytes32(0), // sourceNttManagerAddress
            bytes32(0), // recipientNttManagerAddress
            uint16(managerMessage.length),
            managerMessage
        );
    }

    // ─── Observers ──────────────────────────────────────────────

    function _dispatchCalls() internal view returns (uint256) {
        return DispatchRecorder(DISPATCH).calls();
    }

    /// @dev The three fields the landing encodes into `currencies.transfer`.
    function _decodedDispatch()
        internal
        view
        returns (uint8 pallet, uint8 callIndex, bytes32 recipient, uint32 currencyId, uint32 compactAmount, uint256 length)
    {
        bytes memory cd = DispatchRecorder(DISPATCH).lastCall();
        length = cd.length;
        pallet = uint8(cd[0]);
        callIndex = uint8(cd[1]);
        assembly {
            recipient := mload(add(add(cd, 0x20), 2))
        }
        currencyId = uint32(uint256(uint8(cd[34]))) | (uint32(uint256(uint8(cd[35]))) << 8)
            | (uint32(uint256(uint8(cd[36]))) << 16) | (uint32(uint256(uint8(cd[37]))) << 24);
        compactAmount = uint32(uint256(uint8(cd[38]))) | (uint32(uint256(uint8(cd[39]))) << 8)
            | (uint32(uint256(uint8(cd[40]))) << 16) | (uint32(uint256(uint8(cd[41]))) << 24);
    }

    /// @dev Calls a function that may not exist on the source under test.
    function _try(address target, bytes memory data) internal returns (bool ok, bytes memory ret) {
        (ok, ret) = target.call(data);
    }

    function _revertSelector(bytes memory ret) internal pure returns (bytes4 sel) {
        if (ret.length < 4) return bytes4(0);
        assembly {
            sel := mload(add(ret, 0x20))
        }
    }

    /// @dev Human-readable revert data: the string of `Error(string)`, or the raw selector.
    function _reason(bytes memory ret) internal pure returns (string memory) {
        if (ret.length < 4) return "<no revert data>";
        bytes4 sel = _revertSelector(ret);
        if (sel == 0x08c379a0 && ret.length > 68) {
            bytes memory message = new bytes(ret.length - 68);
            for (uint256 i = 0; i < message.length; i++) {
                message[i] = ret[i + 68];
            }
            return string(message);
        }
        return string(abi.encodePacked("selector ", _hex(sel)));
    }

    function _hex(bytes4 value) internal pure returns (string memory) {
        bytes memory digits = "0123456789abcdef";
        bytes memory out = new bytes(10);
        out[0] = "0";
        out[1] = "x";
        for (uint256 i = 0; i < 4; i++) {
            uint8 b = uint8(value[i]);
            out[2 + i * 2] = digits[b >> 4];
            out[3 + i * 2] = digits[b & 0x0f];
        }
        return string(out);
    }
}
