// SPDX-License-Identifier: MIT
pragma solidity 0.8.20;

import { IERC20 } from "@openzeppelin/contracts/interfaces/IERC20.sol";
import { SafeERC20 } from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import { Ownable } from "@openzeppelin/contracts/access/Ownable.sol";
import { Pausable } from "@openzeppelin/contracts/utils/Pausable.sol";
import { ReentrancyGuard } from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import { EIP712 } from "@openzeppelin/contracts/utils/cryptography/EIP712.sol";
import { ECDSA } from "@openzeppelin/contracts/utils/cryptography/ECDSA.sol";

import { L1VaultFixed } from "./L1VaultFixed.sol";

/// @title L1BossBridgeFixed — 修复版桥
/// @notice 对照 M1/M2 的不变式逐条修复（原 `src/` 保持只读）：
///         I1  入金只接受 `msg.sender` 出资；禁止 vault/self 作为 from；校验实际到账额；
///         I2  事件携带单调 `depositId`；
///         I3  出金走 EIP-712，绑定 chainId / verifyingContract / nonce / deadline；
///         I4  限额判 `totalDeposited` 累计量，不再因出金而复生；
///         I5  删除任意 `(target,value,data)` call，出金收窄为 `vault.transferOut`；
///         I6  vault 不再对 bridge 做无限额度授权；
///         I7  `from` 必须是真实出资方。
contract L1BossBridgeFixed is Ownable, Pausable, ReentrancyGuard, EIP712 {
    using SafeERC20 for IERC20;

    /// @notice 累计入金上限（一次性设定，不可事后放宽）
    uint256 public immutable DEPOSIT_LIMIT;

    /// @notice 累计入金总额 —— I4 的判定依据
    uint256 public totalDeposited;

    /// @notice 入金序号 —— I2 的链上唯一标识
    uint256 public depositCount;

    IERC20 public immutable token;
    L1VaultFixed public immutable vault;

    mapping(address account => bool isSigner) public signers;

    /// @notice I3：一次性 nonce 位图
    mapping(uint256 nonce => bool used) public usedNonce;

    bytes32 private constant WITHDRAWAL_TYPEHASH =
        keccak256("Withdrawal(address to,uint256 amount,uint256 nonce,uint256 deadline)");

    error L1BossBridgeFixed__DepositLimitReached();
    error L1BossBridgeFixed__Unauthorized();
    error L1BossBridgeFixed__CallerNotDepositor();
    error L1BossBridgeFixed__InvalidTransferAmount();
    error L1BossBridgeFixed__ZeroAmount();
    error L1BossBridgeFixed__NonceAlreadyUsed();
    error L1BossBridgeFixed__Expired();

    event Deposit(uint256 indexed depositId, address indexed from, address indexed to, uint256 amount);
    event Withdrawal(address indexed to, uint256 amount, uint256 nonce);

    constructor(IERC20 _token, uint256 _depositLimit) Ownable(msg.sender) EIP712("L1BossBridgeFixed", "1") {
        token = _token;
        DEPOSIT_LIMIT = _depositLimit;
        vault = new L1VaultFixed(_token);
    }

    function pause() external onlyOwner {
        _pause();
    }

    function unpause() external onlyOwner {
        _unpause();
    }

    function setSigner(address account, bool enabled) external onlyOwner {
        signers[account] = enabled;
    }

    // ------------------------------------------------------------------
    // 入金：修 I1 / I4 / I7
    // ------------------------------------------------------------------
    function depositTokensToL2(address from, address l2Recipient, uint256 amount)
        external
        whenNotPaused
        nonReentrant
    {
        // I7 / I1：出资方必须就是调用者。
        // vault 与 bridge 自身都没有调用本函数的能力，因此"自转账空转"被结构性消除，
        // 不需要额外的 `from == address(vault)` 特判。
        if (from != msg.sender) revert L1BossBridgeFixed__CallerNotDepositor();
        if (amount == 0) revert L1BossBridgeFixed__ZeroAmount();

        // I4：限额判累计，出金不会重新释放额度。
        // 先判后转：既省 gas，也不产生"转账成功后才回滚"的副作用；用减法形式避免溢出。
        if (amount > DEPOSIT_LIMIT - totalDeposited) revert L1BossBridgeFixed__DepositLimitReached();

        // I1：safeTransferFrom + 到账额校验，覆盖"返回 false"与"扣手续费"两类代币
        uint256 balanceBefore = token.balanceOf(address(vault));
        token.safeTransferFrom(from, address(vault), amount);
        uint256 received = token.balanceOf(address(vault)) - balanceBefore;
        if (received != amount) revert L1BossBridgeFixed__InvalidTransferAmount();

        totalDeposited += received;

        // I2：单调序号，链下可幂等
        depositCount += 1;
        emit Deposit(depositCount, from, l2Recipient, received);
    }

    // ------------------------------------------------------------------
    // 出金：修 I3 / I5
    // ------------------------------------------------------------------
    function withdrawTokensToL1(
        address to,
        uint256 amount,
        uint256 nonce,
        uint256 deadline,
        uint8 v,
        bytes32 r,
        bytes32 s
    )
        external
        whenNotPaused
        nonReentrant
    {
        if (block.timestamp > deadline) revert L1BossBridgeFixed__Expired();
        if (usedNonce[nonce]) revert L1BossBridgeFixed__NonceAlreadyUsed();

        bytes32 structHash = keccak256(abi.encode(WITHDRAWAL_TYPEHASH, to, amount, nonce, deadline));
        // 域绑定：chainId + verifyingContract 由 EIP712 提供
        address signer = ECDSA.recover(_hashTypedDataV4(structHash), v, r, s);
        if (!signers[signer]) revert L1BossBridgeFixed__Unauthorized();

        usedNonce[nonce] = true;

        // I5：唯一可执行动作就是"从 vault 转账给 to"
        vault.transferOut(to, amount);
        emit Withdrawal(to, amount, nonce);
    }

    /// @notice 供链下/测试计算待签 digest，避免签名域漂移
    function hashWithdrawal(address to, uint256 amount, uint256 nonce, uint256 deadline) external view returns (bytes32) {
        return _hashTypedDataV4(keccak256(abi.encode(WITHDRAWAL_TYPEHASH, to, amount, nonce, deadline)));
    }
}
