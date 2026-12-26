// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

contract YieldScheduleDelta {
    MockERC20 public immutable asset;
    address public immutable distributor;

    uint256 public totalDeposits;
    mapping(address => uint256) public deposits;

    uint256 public periodStart;
    uint256 public periodFinish;
    uint256 public lastUpdateTime;
    uint256 public rewardRate;
    uint256 public scheduledReward;
    uint256 public totalAccruedYield;

    constructor(MockERC20 _asset, address _distributor) {
        asset = _asset;
        distributor = _distributor;
    }

    function scheduleYield(uint256 amount, uint256 startTime, uint256 duration) external {
        require(msg.sender == distributor, "ONLY_DISTRIBUTOR");
        require(amount > 0 && duration > 0, "INVALID_AMOUNT_OR_DURATION");
        require(startTime >= block.timestamp, "START_IN_PAST");
        require(periodFinish == 0 || block.timestamp >= periodFinish, "PERIOD_ACTIVE");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");

        periodStart = startTime;
        periodFinish = startTime + duration;
        lastUpdateTime = startTime;
        scheduledReward = amount;
        rewardRate = amount / duration;
        totalAccruedYield = 0;
    }

    function _accrue() internal {
        if (periodFinish == 0) {
            return;
        }
        uint256 effectiveTime = block.timestamp < periodFinish ? block.timestamp : periodFinish;
        if (effectiveTime > lastUpdateTime) {
            totalAccruedYield += rewardRate * (effectiveTime - lastUpdateTime);
        }
        lastUpdateTime = effectiveTime;
    }

    function accrue() external {
        _accrue();
    }

    function deposit(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        _accrue();
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        deposits[msg.sender] += amount;
        totalDeposits += amount;
    }

    function withdraw(uint256 amount) external {
        require(amount > 0 && deposits[msg.sender] >= amount, "INVALID_WITHDRAW");
        _accrue();
        deposits[msg.sender] -= amount;
        totalDeposits -= amount;
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
