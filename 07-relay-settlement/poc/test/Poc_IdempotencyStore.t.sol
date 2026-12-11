// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

import {TestBase} from "./TestBase.sol";
import {RelayHub} from "relay-chain/RelayHub.sol";
import {RelayInbox} from "relay-chain/RelayInbox.sol";
import {RelayInboxIdempotencyStore} from "relay-chain/RelayInboxIdempotencyStore.sol";

/// A legacy idempotency source that answers the probe made during `addSource`
/// (key == bytes32(0)) but reverts for every real key, simulating a source that
/// was healthy when registered and broke later.
contract BrittleSource {
    function isExecuted(bytes32 key) external pure returns (bool) {
        require(key == bytes32(0), "source unavailable");
        return false;
    }
}

/// M1 finding C6: `isExecuted` loops over external sources without try/catch.
/// One brittle source takes the whole settlement entry point down.
contract PocIdempotencyStore is TestBase {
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

    function setUp() public {
        oracle = vm.addr(ORACLE_PK);
        hub = new RelayHub(address(this));
        hub.grantRole(OPERATOR_ROLE, address(this));

        store = new RelayInboxIdempotencyStore(address(this));
        inbox = new RelayInbox(address(this), address(hub), address(store));
        inbox.grantRole(ORACLE_ROLE, oracle);
        store.grantRole(WRITE_ROLE, address(inbox));
        store.grantRole(WRITE_ROLE, address(this));
        hub.grantRole(OPERATOR_ROLE, address(inbox));
    }

    function _digest(bytes32 key, bytes[] memory actions, uint256 expiration) internal view returns (bytes32) {
        bytes32[] memory h = new bytes32[](actions.length);
        for (uint256 i; i < actions.length; i++) h[i] = keccak256(actions[i]);
        bytes32 structHash = keccak256(abi.encode(EXECUTION_TYPEHASH, key, keccak256(abi.encodePacked(h)), expiration));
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

    /// Baseline: settlement works before a brittle source is registered.
    function test_settlementWorksBeforeSource() public {
        bytes[] memory actions = new bytes[](1);
        actions[0] = abi.encode(uint8(0), address(0xB0B), uint256(1), uint256(10e6));

        uint256 expiration = block.timestamp + 1 hours;
        bytes32 key = keccak256("k-before");
        bytes32 digest = _digest(key, actions, expiration);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ORACLE_PK, digest);

        inbox.execute(
            RelayInbox.Execution({idempotencyKey: key, actions: actions, expiration: expiration}),
            oracle,
            abi.encodePacked(r, s, v)
        );
        assertTrue(inbox.isExecuted(key), "key consumed");
    }

    /// After registering a source that reverts for real keys, every settlement reverts.
    function test_oneBrittleSourceHaltsAllSettlement() public {
        BrittleSource bad = new BrittleSource();
        store.addSource(address(bad)); // passes: the probe uses bytes32(0)

        // Reading any real key now reverts...
        vm.expectRevert(bytes("source unavailable"));
        store.isExecuted(keccak256("anything"));

        // ...so markExecuted reverts...
        vm.expectRevert(bytes("source unavailable"));
        store.markExecuted(keccak256("k-1"));

        // ...and so does the signed execution, before any action runs.
        bytes[] memory actions = new bytes[](1);
        actions[0] = abi.encode(uint8(0), address(0xB0B), uint256(1), uint256(10e6));
        uint256 expiration = block.timestamp + 1 hours;
        bytes32 key = keccak256("k-after");
        bytes32 digest = _digest(key, actions, expiration);
        (uint8 v, bytes32 r, bytes32 s) = vm.sign(ORACLE_PK, digest);

        vm.expectRevert(bytes("source unavailable"));
        inbox.execute(
            RelayInbox.Execution({idempotencyKey: key, actions: actions, expiration: expiration}),
            oracle,
            abi.encodePacked(r, s, v)
        );
    }
}
