// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

contract MultiVenueCreditZeta {
    MockERC20 public immutable asset;

    uint256 public constant BPS = 10_000;
    uint256 public constant TIER_A_LTV_BPS = 8_500;
    uint256 public constant TIER_B_LTV_BPS = 5_000;

    mapping(address => uint256) public tierACollateral;
    mapping(address => uint256) public tierBCollateral;
    mapping(address => uint256) public debtOf;
    uint256 public totalPoolLiquidity;

    constructor(MockERC20 _asset) {
        asset = _asset;
    }

    function seedLiquidity(uint256 amount) external {
        require(amount > 0, "ZERO_LIQUIDITY");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        totalPoolLiquidity += amount;
    }

    function maxBorrowable(address user) public view returns (uint256) {
        return (tierACollateral[user] * TIER_A_LTV_BPS) / BPS
            + (tierBCollateral[user] * TIER_B_LTV_BPS) / BPS;
    }

    function isSolvent(address user) public view returns (bool) {
        return debtOf[user] <= maxBorrowable(user);
    }

    function depositTierA(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        tierACollateral[msg.sender] += amount;
    }

    function depositTierB(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        tierBCollateral[msg.sender] += amount;
    }

    function borrow(uint256 amount) external {
        require(amount > 0 && amount <= totalPoolLiquidity, "INVALID_BORROW");
        debtOf[msg.sender] += amount;
        require(isSolvent(msg.sender), "INSOLVENT");
        totalPoolLiquidity -= amount;
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }

    function repay(uint256 amount) external {
        require(amount > 0 && debtOf[msg.sender] >= amount, "INVALID_REPAY");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        debtOf[msg.sender] -= amount;
        totalPoolLiquidity += amount;
    }

    function withdrawTierA(uint256 amount) external {
        require(amount > 0 && tierACollateral[msg.sender] >= amount, "INVALID_WITHDRAW");
        tierACollateral[msg.sender] -= amount;
        require(isSolvent(msg.sender), "INSOLVENT");
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }

    function migrateTierAToTierB(uint256 amount) external {
        require(amount > 0 && tierACollateral[msg.sender] >= amount, "INVALID_MIGRATION");
        tierACollateral[msg.sender] -= amount;
        tierBCollateral[msg.sender] += amount;
    }
}
