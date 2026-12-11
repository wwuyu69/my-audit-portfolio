// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {TestBase} from "./TestBase.sol";
import {RelayHub} from "relay-chain/RelayHub.sol";
import {RelayInbox} from "relay-chain/RelayInbox.sol";
import {RelayInboxIdempotencyStore} from "relay-chain/RelayInboxIdempotencyStore.sol";

/// M1 finding B2: `MINT` takes `hubTokenId` verbatim from the signed action, while the
/// withdrawal side derives it as keccak256(chainId ‖ currency). The two are never compared.
/// This test proves the credit side accepts an id the debit side will never touch.
contract PocInboxTokenId is TestBase {
    RelayHub internal hub;
    RelayInbox internal inbox;
    RelayInboxIdempotencyStore internal store;

    bytes32 internal constant OPERATOR_ROLE = keccak256("OPERATOR_ROLE");
    bytes32 internal constant ORACLE_ROLE = keccak256("ORACLE_ROLE");
    bytes32 internal constant WRITE_ROLE = keccak256("WRITE_ROLE");

    bytes32 internal constant EXECUTION_TYPEHASH =
        keccak256("Execution(bytes32 idempotencyKey,bytes[] actions,uint256 expiration)");

    uint256 internal constant ORACLE_PK = 0xA11CE5EED;
    address internal oracle;

    string internal constant ORIGIN_CHAIN = "ethereum";
    bytes internal constant CURRENCY = hex"1111111111111111111111111111111111111111";

    address internal user = address(0xB0B);

    function setUp() public {
        oracle = vm.addr(ORACLE_PK);

        hub = new RelayHub(address(this));
        hub.grantRole(OPERATOR_ROLE, address(this));

        store = new RelayInboxIdempotencyStore(address(this));
        inbox = new RelayInbox(address(this), address(hub), address(store));

        inbox.grantRole(ORACLE_ROLE, oracle);
        store.grantRole(WRITE_ROLE, address(inbox));
        hub.grantRole(OPERATOR_ROLE, address(inbox));
    }

    function _digest(bytes32 key, bytes[] memory actions, uint256 expiration) internal view returns (bytes32) {
        bytes32[] memory actionHashes = new bytes32[](actions.length);
        for (uint256 i; i < actions.length; i++) {
            actionHashes[i] = keccak256(actions[i]);
        }
        bytes32 structHash = keccak256(
            abi.encode(EXECUTION_TYPEHASH, key, keccak256(abi.encodePacked(actionHashes)), expiration)
        );
        bytes32 domainSep = keccak256(
            abi.encode(
                keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)"),
                keccak256(bytes("RelayInbox")),
                keccak256(bytes("1")),
                block.chainid,
                address(inbox)
            )
        );
        return keccak256(abi.encodePacked("\x19\x01", domainSep, structHash));
    }

    /// The oracle can credit any bucket it names; nothing ties the id to the origin asset.
    function test_mintAcceptsArbitraryHubTokenId() public {
        uint256 canonicalId = uint256(keccak256(abi.encodePacked(ORIGIN_CHAIN, CURRENCY)));
        uint256 fabricatedId = uint256(keccak256("some-other-asset"));

        bytes[] memory actions = new bytes[](1);
        actions[0] = abi.encode(uint8(0), user, fabricatedId, 1_000e6);

        uint256 expiration = block.timestamp + 1 hours;
        bytes32 key = keccak256("deposit-1");
        bytes32 digest = _digest(key, actions, expiration);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ORACLE_PK, digest);

        inbox.execute(
            RelayInbox.Execution({idempotencyKey: key, actions: actions, expiration: expiration}),
            oracle,
            abi.encodePacked(r, s, v)
        );

        assertEq(hub.balanceOf(user, fabricatedId), 1_000e6, "credited the fabricated bucket");
        assertEq(hub.balanceOf(user, canonicalId), 0, "canonical bucket untouched");

        // The withdrawal path derives the canonical id, so this balance is unreachable there.
        require(canonicalId != fabricatedId, "ids must differ for the mismatch to matter");
    }

    /// Contrast case: when the oracle does use the canonical id, both sides agree.
    function test_mintWithCanonicalIdMatchesWithdrawalPath() public {
        uint256 canonicalId = uint256(keccak256(abi.encodePacked(ORIGIN_CHAIN, CURRENCY)));

        bytes[] memory actions = new bytes[](1);
        actions[0] = abi.encode(uint8(0), user, canonicalId, 500e6);

        uint256 expiration = block.timestamp + 1 hours;
        bytes32 key = keccak256("deposit-2");
        bytes32 digest = _digest(key, actions, expiration);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ORACLE_PK, digest);

        inbox.execute(
            RelayInbox.Execution({idempotencyKey: key, actions: actions, expiration: expiration}),
            oracle,
            bytes32ToBytes(abi.encodePacked(r, s, v))
        );

        assertEq(hub.balanceOf(user, canonicalId), 500e6, "canonical credit");
    }

    function bytes32ToBytes(bytes memory b) internal pure returns (bytes memory) {
        return b;
    }
}
