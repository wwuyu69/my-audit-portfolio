// SPDX-License-Identifier: MIT
pragma solidity ^0.8.22;

import {IWormhole} from "wormhole-solidity-sdk/interfaces/IWormhole.sol";

/// @notice A Wormhole core the test drives directly.
/// @dev Not `is IWormhole`: the receivers only need the selectors they call, and matching the
///      signatures field-for-field is what makes the ABI encode identically. Inheriting the real
///      interface would force implementing twenty functions this audit never touches.
contract MockWormhole {
    uint8 internal vVersion = 1;
    uint32 internal vTimestamp;
    uint32 internal vNonce;
    uint16 internal vChain = 999;
    bytes32 internal vEmitter;
    uint64 internal vSequence;
    uint8 internal vConsistency = 200;
    bytes internal vPayload;
    bytes32 internal vHash;

    uint8 internal pVersion = 1;
    uint32 internal pTimestamp;
    uint32 internal pNonce;
    uint16 internal pChain = 999;
    bytes32 internal pEmitter;
    uint64 internal pSequence;
    uint8 internal pConsistency = 200;
    bytes internal pPayload;
    bytes32 internal pHash;

    bool public verifyOk = true;
    string public verifyReason;
    uint16 public localChainId = 30;
    uint256 public messageFee;
    uint64 public nextPublishSequence = 1;
    uint256 public publishCount;

    function setVerified(
        uint16 chainId_,
        bytes32 emitter_,
        uint64 sequence_,
        uint32 timestamp_,
        bytes calldata payload_,
        bytes32 hash_
    ) external {
        vChain = chainId_;
        vEmitter = emitter_;
        vSequence = sequence_;
        vTimestamp = timestamp_;
        vPayload = payload_;
        vHash = hash_;
        vConsistency = 200;
    }

    function setParsed(
        uint16 chainId_,
        bytes32 emitter_,
        uint64 sequence_,
        uint32 timestamp_,
        bytes calldata payload_,
        bytes32 hash_
    ) external {
        pChain = chainId_;
        pEmitter = emitter_;
        pSequence = sequence_;
        pTimestamp = timestamp_;
        pPayload = payload_;
        pHash = hash_;
        pConsistency = 200;
    }

    function setVerify(bool ok, string calldata reason) external {
        verifyOk = ok;
        verifyReason = reason;
    }

    function setLocalChainId(uint16 id) external {
        localChainId = id;
    }

    function chainId() external view returns (uint16) {
        return localChainId;
    }

    function parseAndVerifyVM(bytes calldata)
        external
        view
        returns (IWormhole.VM memory vm, bool valid, string memory reason)
    {
        vm = IWormhole.VM({
            version: vVersion,
            timestamp: vTimestamp,
            nonce: vNonce,
            emitterChainId: vChain,
            emitterAddress: vEmitter,
            sequence: vSequence,
            consistencyLevel: vConsistency,
            payload: vPayload,
            guardianSetIndex: 0,
            signatures: new IWormhole.Signature[](0),
            hash: vHash
        });
        valid = verifyOk;
        reason = verifyReason;
    }

    function parseVM(bytes calldata) external view returns (IWormhole.VM memory vm) {
        vm = IWormhole.VM({
            version: pVersion,
            timestamp: pTimestamp,
            nonce: pNonce,
            emitterChainId: pChain,
            emitterAddress: pEmitter,
            sequence: pSequence,
            consistencyLevel: pConsistency,
            payload: pPayload,
            guardianSetIndex: 0,
            signatures: new IWormhole.Signature[](0),
            hash: pHash
        });
    }

    function publishMessage(uint32, bytes memory, uint8) external payable returns (uint64) {
        publishCount++;
        return nextPublishSequence++;
    }
}

/// @notice Minimal ERC20 with a configurable precision.
contract MockERC20 {
    string public name;
    string public symbol;
    uint8 public immutable decimals;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor(string memory n, string memory s, uint8 d) {
        name = n;
        symbol = s;
        decimals = d;
    }

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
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
        if (allowance[from][msg.sender] != type(uint256).max) {
            allowance[from][msg.sender] -= amount;
        }
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}

/// @notice Stands in for the `0x…0401` dispatch precompile: records the call it receives.
/// @dev Etched at the precompile address with `vm.etch`, so its storage lives at `0x…0401`.
///      Not payable: the landing's dispatch call carries no value, and a payable fallback would
///      make the `address → contract` cast illegal at every call site.
contract DispatchRecorder {
    uint256 public calls;
    bytes public lastCall;

    fallback() external {
        calls += 1;
        lastCall = msg.data;
    }
}

/// @notice NTT manager surface the settlement assertions read.
contract MockNttManager {
    bool public executed;
    uint64 public queuedAt;
    address public token;
    uint256 public deliveryPrice;

    constructor(address token_) {
        token = token_;
    }

    function setExecuted(bool v) external {
        executed = v;
    }

    function setQueuedAt(uint64 v) external {
        queuedAt = v;
    }

    function isMessageExecuted(bytes32) external view returns (bool) {
        return executed;
    }

    function getInboundQueuedTransfer(bytes32)
        external
        view
        returns (uint72 amount, uint64 txTimestamp, address recipient)
    {
        return (0, queuedAt, address(0));
    }

    function quoteDeliveryPrice(uint16, bytes memory)
        external
        view
        returns (uint256[] memory perTransceiver, uint256 total)
    {
        perTransceiver = new uint256[](0);
        total = deliveryPrice;
    }

    function transfer(uint256, uint16, bytes32) external payable returns (uint64) {
        return 1;
    }
}

/// @notice NTT Wormhole transceiver surface `IntentReceiver` talks to.
contract MockTransceiver {
    address public nttManager;
    bool public consumed;
    uint256 public receiveCalls;

    constructor(address manager) {
        nttManager = manager;
    }

    function setConsumed(bool v) external {
        consumed = v;
    }

    function isVAAConsumed(bytes32) external view returns (bool) {
        return consumed;
    }

    function receiveMessage(bytes memory) external {
        receiveCalls++;
    }
}

/// @notice The one downstream call `OracleReceiver` makes.
contract MockManagedOracle {
    int256 public lastPrice;
    uint256 public calls;

    function setPrice(int256 price) external {
        lastPrice = price;
        calls++;
    }
}

/// @notice HOLLAR token surface the facilitator's initializer reads.
contract MockGhoToken {
    uint8 public decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    mapping(address => uint256) public bucketCapacity;
    mapping(address => uint256) public bucketLevel;

    function setBucket(address facilitator, uint256 capacity, uint256 level) external {
        bucketCapacity[facilitator] = capacity;
        bucketLevel[facilitator] = level;
    }

    function getFacilitatorBucket(address facilitator) external view returns (uint256, uint256) {
        return (bucketCapacity[facilitator], bucketLevel[facilitator]);
    }

    function mint(address account, uint256 amount) external {
        balanceOf[account] += amount;
        totalSupply += amount;
    }

    function burn(uint256 amount) external {
        balanceOf[msg.sender] -= amount;
        totalSupply -= amount;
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
        allowance[from][msg.sender] -= amount;
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
        return true;
    }
}
