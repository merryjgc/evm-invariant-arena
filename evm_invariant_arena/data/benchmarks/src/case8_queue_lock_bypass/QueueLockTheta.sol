// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title QueueLockTheta
/// @notice Clean-room share-locked vault with asynchronous withdrawal queue tickets for defensive formal verification.
contract QueueLockTheta {
    MockERC20 public immutable asset;

    uint256 public constant DEFAULT_LOCK_PERIOD = 86_400;

    uint256 public immutable shareLockPeriod;
    uint256 public totalShares;
    uint256 public nextRequestId = 1;

    struct WithdrawTicket {
        address owner;
        uint256 shares;
        bool active;
    }

    mapping(address => uint256) public sharesOf;
    mapping(address => uint256) public unlockTime;
    mapping(uint256 => WithdrawTicket) public tickets;

    constructor(MockERC20 _asset) {
        asset = _asset;
        shareLockPeriod = DEFAULT_LOCK_PERIOD;
    }

    function deposit(uint256 amount) external returns (uint256 shares) {
        require(amount > 0, "ZERO_DEPOSIT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        shares = amount;
        sharesOf[msg.sender] += shares;
        totalShares += shares;
        unlockTime[msg.sender] = block.timestamp + shareLockPeriod;
    }

    function transfer(address to, uint256 shares) external {
        require(to != address(0), "ZERO_RECIPIENT");
        require(shares > 0 && sharesOf[msg.sender] >= shares, "INSUFFICIENT_SHARES");
        require(block.timestamp >= unlockTime[msg.sender], "SHARES_LOCKED");
        sharesOf[msg.sender] -= shares;
        sharesOf[to] += shares;
    }

    function instantWithdraw(uint256 shares) external {
        require(shares > 0 && sharesOf[msg.sender] >= shares, "INSUFFICIENT_SHARES");
        require(block.timestamp >= unlockTime[msg.sender], "SHARES_LOCKED");
        sharesOf[msg.sender] -= shares;
        totalShares -= shares;
        require(asset.transfer(msg.sender, shares), "TRANSFER_OUT_FAILED");
    }

    function queueWithdraw(uint256 shares) external returns (uint256 reqId) {
        require(shares > 0 && sharesOf[msg.sender] >= shares, "INSUFFICIENT_SHARES");
        sharesOf[msg.sender] -= shares;
        reqId = nextRequestId++;
        tickets[reqId] = WithdrawTicket({owner: msg.sender, shares: shares, active: true});
    }

    function cancelQueuedWithdraw(uint256 reqId, address receiver) external {
        WithdrawTicket storage t = tickets[reqId];
        require(t.active && t.owner == msg.sender, "INVALID_TICKET");
        require(receiver != address(0), "ZERO_RECEIVER");
        t.active = false;
        sharesOf[receiver] += t.shares;
    }

    function claimQueuedWithdraw(uint256 reqId) external {
        WithdrawTicket storage t = tickets[reqId];
        require(t.active && t.owner == msg.sender, "INVALID_TICKET");
        require(block.timestamp >= unlockTime[t.owner], "SHARES_LOCKED");
        t.active = false;
        totalShares -= t.shares;
        require(asset.transfer(msg.sender, t.shares), "TRANSFER_OUT_FAILED");
    }
}
