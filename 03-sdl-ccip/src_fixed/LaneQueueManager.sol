// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title LaneQueueManager
/// @notice FIFO 赎回队列，带**有界优先级保证**（M3/F-03b）。
/// @dev 与基线版本的三点差别：
///        1. 每个请求在入队时固化 `deadline = now + queueTimeout`，治理改参不影响已在队请求；
///        2. 新增 `Forfeited` 状态：到期且不可支付者可放弃优先级（打标 + 事件），不再阻塞他人；
///        3. 删除改为**任意位置**（`remove(id)`），并用 `pending` 计数器取代 `tail - head + 1` 推算。
///
///      v1 政策不变：请求一旦入队不可由 LP 主动取消；放弃的只是"顺序优先权"，本金不动。
contract LaneQueueManager {
  error OnlyVault();
  error InvalidVault();
  error EmptyQueue();
  error InvalidRequest();
  error NotExpired(uint256 requestId, uint64 deadline);

  enum RequestStatus {
    None, // 不存在 / 已处理
    Pending, // 排队中，受严格 FIFO 保护
    Forfeited, // 已放弃优先级，不再阻塞他人，仍可被支付
    Processed // 预留（当前用 None 表示已移除，保留枚举位以免未来迁移）
  }

  struct RedeemRequest {
    uint256 requestId;
    address owner;
    address receiver;
    uint256 shares;
    uint64 enqueuedAt;
    uint64 deadline; // 入队时固化的"优先级到期时间"
    RequestStatus status;
  }

  address public immutable vault;
  uint256 public headRequestId; // 扫描起点（可能指向已删除槽位）
  uint256 public tailRequestId; // 已分配的最大 id
  uint256 public pending; // 存活条目计数

  uint256 private _nextRequestId;
  mapping(uint256 => RedeemRequest) private _requests;

  event Enqueued(
    uint256 indexed requestId, address indexed owner, address indexed receiver, uint256 shares, uint64 deadline
  );
  event PriorityForfeited(uint256 indexed requestId, address indexed owner, uint64 enqueuedAt, uint64 forfeitedAt);
  event Dequeued(uint256 indexed requestId, address indexed owner, address indexed receiver, uint256 shares);

  modifier onlyVault() {
    if (msg.sender != vault) revert OnlyVault();
    _;
  }

  constructor(address vault_) {
    if (vault_ == address(0)) revert InvalidVault();
    vault = vault_;
  }

  function enqueue(address owner, address receiver, uint256 shares, uint64 deadline)
    external
    onlyVault
    returns (uint256 requestId)
  {
    if (owner == address(0) || receiver == address(0) || shares == 0) revert InvalidRequest();

    requestId = ++_nextRequestId;
    tailRequestId = requestId;
    if (pending == 0) headRequestId = requestId;
    pending += 1;

    _requests[requestId] = RedeemRequest({
      requestId: requestId,
      owner: owner,
      receiver: receiver,
      shares: shares,
      enqueuedAt: uint64(block.timestamp),
      deadline: deadline,
      status: RequestStatus.Pending
    });

    emit Enqueued(requestId, owner, receiver, shares, deadline);
  }

  /// @notice 队首的"未放弃"请求（严格 FIFO 视角）
  function peek() external view returns (bool exists, RedeemRequest memory request) {
    return peekFrom(headRequestId, RequestStatus.Pending);
  }

  /// @notice 从 `startId` 起查找第一个指定状态的请求（供金库两遍扫描使用）
  function peekFrom(uint256 startId, RequestStatus status)
    public
    view
    returns (bool exists, RedeemRequest memory request)
  {
    uint256 id = startId;
    uint256 tail = tailRequestId;
    while (id <= tail) {
      RedeemRequest storage r = _requests[id];
      if (r.status == status) {
        return (true, r);
      }
      unchecked {
        id++;
      }
    }
    return (false, request);
  }

  /// @notice 放弃某请求的顺序优先权（仅当已过 deadline）。不删除、不转账。
  function forfeit(uint256 requestId) external onlyVault returns (bool) {
    RedeemRequest storage r = _requests[requestId];
    if (r.status != RequestStatus.Pending) revert InvalidRequest();
    if (block.timestamp < r.deadline) revert NotExpired(requestId, r.deadline);

    r.status = RequestStatus.Forfeited;
    emit PriorityForfeited(requestId, r.owner, r.enqueuedAt, uint64(block.timestamp));
    return true;
  }

  /// @notice 任意位置移除（支付或放弃后清理）。返回被移除的请求快照。
  /// @dev 声明为 public 以便 `dequeue()` 内部复用（external 在合约内不可见）。
  function remove(uint256 requestId) public onlyVault returns (RedeemRequest memory request) {
    RedeemRequest storage r = _requests[requestId];
    if (r.status == RequestStatus.None) revert InvalidRequest();

    request = r;
    delete _requests[requestId];
    pending -= 1;
    if (requestId == headRequestId) _advanceHead();

    emit Dequeued(request.requestId, request.owner, request.receiver, request.shares);
  }

  /// @notice 兼容包装：移除队首的 Pending 请求
  function dequeue() external onlyVault returns (RedeemRequest memory) {
    (bool exists, RedeemRequest memory head) = peekFrom(headRequestId, RequestStatus.Pending);
    if (!exists) revert EmptyQueue();
    return remove(head.requestId);
  }

  function pendingCount() external view returns (uint256) {
    return pending;
  }

  function getRequest(uint256 requestId) external view returns (RedeemRequest memory) {
    return _requests[requestId];
  }

  function _advanceHead() internal {
    uint256 h = headRequestId;
    uint256 t = tailRequestId;
    while (h <= t && _requests[h].status == RequestStatus.None) {
      unchecked {
        h++;
      }
    }
    headRequestId = h;
  }
}
