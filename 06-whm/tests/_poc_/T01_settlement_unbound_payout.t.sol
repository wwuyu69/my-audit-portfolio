// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {BasejumpReceiver} from "src/basejump/BasejumpReceiver.sol";
import {BasejumpFixture} from "../_holds_/fixtures/BasejumpFixture.sol";

/// @title T01 · S-01 — a fast-path message pays out with no settlement behind it
/// @notice The whole corridor is deployed with liquidity and an authorized emitter, and **no NTT
///         manager is consulted at all**: no settlement VAA, no digest, no rate-limit state. The
///         receiver delivers and the landing issues the transfer.
contract T01_SettlementUnboundPayout is BasejumpFixture {
    function setUp() public {
        _deployCorridor();
    }

    function test_POC_payout_without_any_settlement() public {
        // 7 is a sequence that no manager ever produced.
        bytes memory vaa = _armFastPath(SOURCE_CHAIN, emitterWord, 7, PAYOUT);

        (bool ok, bytes memory ret) =
            address(receiver).call(abi.encodeWithSelector(BasejumpReceiver.completeTransfer.selector, vaa));

        assertTrue(ok, string.concat("POC: baseline receiver refused the message: ", _reason(ret)));
        assertEq(_dispatchCalls(), 1, "POC: the landing issued currencies.transfer");

        // It took the pay branch, not the queue branch: the pool had liquidity, so nothing was
        // recorded as pending.
        assertEq(landing.pendingTail(), 0, "POC: paid immediately, nothing queued");

        (
            uint8 pallet,
            uint8 callIndex,
            bytes32 recipient,
            uint32 currencyId,
            uint32 compactAmount,
            uint256 length
        ) = _decodedDispatch();

        assertEq(pallet, 79, "POC: currencies pallet");
        assertEq(callIndex, 0, "POC: transfer call");
        assertEq(recipient, bytes32(uint256(uint160(RECIPIENT))), "POC: paid to the message's recipient");
        assertEq(currencyId, uint32(uint160(address(destAsset))), "POC: pool asset");
        assertEq(compactAmount, (uint32(PAYOUT) << 2) | 2, "POC: full claimed amount, SCALE compact u128 (4-byte mode)");
        assertEq(length, 42, "POC: 1 + 1 + 32 + 4 + 4 bytes");
    }

    /// @dev The same call twice: the VAA's wormhole hash guards replay, so the second attempt dies
    ///      in the base class. Recorded here so the poc run also shows the one defence that *is*
    ///      present — replay, but not settlement.
    function test_POC_replay_is_the_only_guard() public {
        bytes memory vaa = _armFastPath(SOURCE_CHAIN, emitterWord, 7, PAYOUT);

        (bool first,) = address(receiver).call(abi.encodeWithSelector(BasejumpReceiver.completeTransfer.selector, vaa));
        (bool second,) = address(receiver).call(abi.encodeWithSelector(BasejumpReceiver.completeTransfer.selector, vaa));

        assertTrue(first, "POC: first delivery accepted");
        assertFalse(second, "POC: second delivery refused by processedVaas");
        assertEq(_dispatchCalls(), 1, "POC: exactly one payout");
    }
}
