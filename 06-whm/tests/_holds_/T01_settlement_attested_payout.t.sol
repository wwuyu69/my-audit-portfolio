// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {BasejumpFixture} from "./fixtures/BasejumpFixture.sol";

/// @title T01 · S-01 — the payout must be funded by a settlement that actually released
/// @notice Same deployment and parameters as `_poc_/T01`: only the input path changes. Here a
///         settlement exists and is attested (or not) through the corridor's own manager, and the
///         test asks whether the payout is refused until it has been.
/// @dev `attestSettlement` / `setNttManager` / `setPayoutDecimals` do not exist on the pristine
///      contract, so every call to them goes through a low-level call: one file compiles against
///      both the baseline and the patched source, which is what makes the two runs comparable.
contract T01_SettlementAttestedPayout is BasejumpFixture {
    uint64 internal constant SEQ = 7;
    /// @dev The fast path pays net; the settlement delivers gross.
    uint256 internal constant GROSS = PAYOUT + 100000;

    function setUp() public {
        _deployCorridor();
    }

    function test_HOLDS_payout_refused_until_settlement_attested() public {
        bytes memory fastPath = _armFastPath(SOURCE_CHAIN, emitterWord, SEQ, PAYOUT);

        (bool beforeOk, bytes memory beforeRet) = _complete(fastPath);
        assertFalse(beforeOk, "HOLDS: payout must be refused while no settlement is attested");
        assertEq(_dispatchCalls(), 0, "HOLDS: nothing paid");
        assertTrue(
            _revertSelector(beforeRet) == bytes4(keccak256("SettlementNotAttested(uint16,uint64)")),
            string.concat("HOLDS: wrong refusal: ", _reason(beforeRet))
        );

        (bool attested, bytes memory attestRet) = _attest(_armSettlement(SEQ, GROSS));
        assertTrue(attested, string.concat("HOLDS: attestation failed: ", _reason(attestRet)));

        fastPath = _armFastPath(SOURCE_CHAIN, emitterWord, SEQ, PAYOUT);
        (bool afterOk,) = _complete(fastPath);
        assertTrue(afterOk, "HOLDS: payout after attestation");
        assertEq(_dispatchCalls(), 1, "HOLDS: exactly one payout, funded by one settlement");
    }

    function test_HOLDS_one_settlement_funds_one_payout() public {
        (bool attested,) = _attest(_armSettlement(SEQ, GROSS));
        assertTrue(attested, "HOLDS: first attestation");

        (bool firstOk,) = _complete(_armFastPath(SOURCE_CHAIN, emitterWord, SEQ, PAYOUT));
        assertTrue(firstOk, "HOLDS: first payout");

        // A different VAA hash for the same claim: this reaches the settlement ledger rather than
        // stopping at the base class's replay guard.
        (bool secondOk, bytes memory ret) =
            _complete(_armFastPath(SOURCE_CHAIN, emitterWord, SEQ, PAYOUT, bytes32("second")));
        assertFalse(secondOk, "HOLDS: the credit left after the fee must not fund a second payout");
        assertTrue(
            _revertSelector(ret) == bytes4(keccak256("SettlementNotAttested(uint16,uint64)")),
            string.concat("HOLDS: wrong refusal: ", _reason(ret))
        );

        (bool again,) = _attest(_armSettlement(SEQ, GROSS));
        assertFalse(again, "HOLDS: the same settlement cannot be attested twice");
        assertEq(_dispatchCalls(), 1, "HOLDS: one payout per settlement");
    }

    function test_HOLDS_attestation_refused_when_manager_has_not_executed() public {
        manager.setExecuted(false);

        (bool ok, bytes memory ret) = _attest(_armSettlement(SEQ, GROSS));
        assertFalse(ok, "HOLDS: an unexecuted settlement must not attest");
        assertTrue(
            _revertSelector(ret) == bytes4(keccak256("SettlementNotReleased(uint64)")),
            string.concat("HOLDS: wrong refusal: ", _reason(ret))
        );
    }

    function test_HOLDS_attestation_refused_when_inbound_queue_holds_it() public {
        manager.setExecuted(true);
        manager.setQueuedAt(uint64(block.timestamp));

        (bool ok, bytes memory ret) = _attest(_armSettlement(SEQ, GROSS));
        assertFalse(ok, "HOLDS: a queued settlement has released nothing");
        assertTrue(
            _revertSelector(ret) == bytes4(keccak256("SettlementNotReleased(uint64)")),
            string.concat("HOLDS: wrong refusal: ", _reason(ret))
        );
    }

    /// @dev A settlement addressed somewhere else did not fund this pool.
    function test_HOLDS_attestation_refused_for_another_recipient() public {
        (bool ok,) = _attest(_armSettlement(SEQ, GROSS, address(0xB0B)));
        assertFalse(ok, "HOLDS: only a settlement to the landing counts");
    }

    // ─── Helpers ────────────────────────────────────────────────

    /// @dev Arms the core with a settlement VAA addressed to `to_`, defaulting to the landing.
    function _armSettlement(uint64 sequence_, uint256 amount_) internal returns (bytes memory) {
        return _armSettlement(sequence_, amount_, address(landing));
    }

    function _armSettlement(uint64 sequence_, uint256 amount_, address to_) internal returns (bytes memory) {
        bytes memory payload = _settlementPayload(sequence_, uint64(amount_), DECIMALS, to_);
        core.setVerified(
            SOURCE_CHAIN,
            bytes32(uint256(uint160(address(manager)))),
            sequence_,
            uint32(block.timestamp),
            payload,
            keccak256(payload)
        );
        return hex"01";
    }

    function _attest(bytes memory vaa) internal returns (bool ok, bytes memory ret) {
        return _try(address(receiver), abi.encodeWithSignature("attestSettlement(bytes)", vaa));
    }

    function _complete(bytes memory vaa) internal returns (bool ok, bytes memory ret) {
        return _try(address(receiver), abi.encodeWithSignature("completeTransfer(bytes)", vaa));
    }

}
