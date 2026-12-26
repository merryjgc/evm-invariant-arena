// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

interface IBatchCallback {
    function onBatchStep(uint256 amount) external;
}

/// @title TransientGuardTau
/// @notice Clean-room vault modeling shared transient-lock clobbering across nested callback & helper calls.
contract TransientGuardTau {
    MockERC20 public immutable token;

    uint256 public constant BPS = 10_000;
    uint256 public constant BATCH_FEE_BPS = 50;

    uint256 public lockState;
    uint256 public syncedEpoch;
    uint256 public totalDeposits;
    mapping(address => uint256) public balances;

    constructor(MockERC20 _token) {
        token = _token;
    }

    function deposit(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(token.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        balances[msg.sender] += amount;
        totalDeposits += amount;
    }

    function syncFeeAccounting() external {
        lockState = 1;
        syncedEpoch += 1;
        lockState = 0;
    }

    function executeProtectedWithdraw(uint256 amount, bool withCallback) external {
        require(lockState == 0, "REENTRANT");
        lockState = 1;

        require(amount > 0 && balances[msg.sender] >= amount, "INSUFFICIENT");
        uint256 fee = (amount * BATCH_FEE_BPS) / BPS;
        uint256 payout = amount - fee;
        require(token.transfer(msg.sender, payout), "TRANSFER_OUT_FAILED");

        if (withCallback) {
            IBatchCallback(msg.sender).onBatchStep(amount);
        }

        uint256 bal = balances[msg.sender];
        uint256 dec = bal >= amount ? amount : bal;
        balances[msg.sender] = bal - dec;
        totalDeposits = totalDeposits >= dec ? totalDeposits - dec : 0;

        lockState = 0;
    }
}
