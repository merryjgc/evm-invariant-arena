// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title OracleDecimalIota
/// @notice Clean-room lending vault modeling collateral/oracle decimal-scaling invariants.
/// @dev Collateral token is accounted in 6-decimal units (1e6 = $1), oracle price uses 8 decimals (1e8 = $1),
///      and debt is denominated in 18-decimal units (1e18 = $1).
contract OracleDecimalIota {
    MockERC20 public immutable collateralToken;
    MockERC20 public immutable debtToken;

    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_LTV_BPS = 8_000;
    uint256 public constant COLLATERAL_SCALE = 1e6;
    uint256 public constant ORACLE_SCALE = 1e8;
    uint256 public constant DEBT_SCALE = 1e18;

    uint256 public oraclePrice = 1e8; // $1.00 in 8-decimal oracle precision

    mapping(address => uint256) public collateralOf;
    mapping(address => uint256) public debtOf;

    constructor(MockERC20 _collateralToken, MockERC20 _debtToken) {
        collateralToken = _collateralToken;
        debtToken = _debtToken;
    }

    function collateralValueUsd18(address user) public view returns (uint256) {
        return (collateralOf[user] * oraclePrice * DEBT_SCALE) / (COLLATERAL_SCALE * COLLATERAL_SCALE);
    }

    function maxBorrowable(address user) public view returns (uint256) {
        return (collateralValueUsd18(user) * MAX_LTV_BPS) / BPS;
    }

    function depositCollateral(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(collateralToken.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        collateralOf[msg.sender] += amount;
    }

    function borrow(uint256 amount) external {
        require(amount > 0, "ZERO_BORROW");
        debtOf[msg.sender] += amount;
        require(debtOf[msg.sender] <= maxBorrowable(msg.sender), "EXCEEDS_LTV");
        require(debtToken.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }

    function repay(uint256 amount) external {
        require(amount > 0 && debtOf[msg.sender] >= amount, "INVALID_REPAY");
        require(debtToken.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        debtOf[msg.sender] -= amount;
    }

    function withdrawCollateral(uint256 amount) external {
        require(amount > 0 && collateralOf[msg.sender] >= amount, "INVALID_WITHDRAW");
        collateralOf[msg.sender] -= amount;
        require(debtOf[msg.sender] <= maxBorrowable(msg.sender), "EXCEEDS_LTV");
        require(collateralToken.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
