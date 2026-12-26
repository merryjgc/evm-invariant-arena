// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

contract LendingGamma {
    MockERC20 public immutable asset;

    uint256 public constant LTV_BPS = 9_500;          // 95%
    uint256 public constant LIQ_BONUS_BPS = 12_000;   // 120% (20% discount)
    uint256 public constant BPS_DENOM = 10_000;

    mapping(address => uint256) public collateralBalance;
    mapping(address => uint256) public debtBalance;
    uint256 public totalCollateral;
    uint256 public totalDebt;
    uint256 public protocolReserve;

    constructor(MockERC20 _asset) {
        asset = _asset;
    }

    function isHealthy(address account) public view returns (bool) {
        return (collateralBalance[account] * LTV_BPS) / BPS_DENOM >= debtBalance[account];
    }

    function depositCollateral(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        collateralBalance[msg.sender] += amount;
        totalCollateral += amount;
    }

    function leverageMint(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        collateralBalance[msg.sender] += amount;
        debtBalance[msg.sender] += amount;
        totalCollateral += amount;
        totalDebt += amount;
        require(isHealthy(msg.sender), "UNHEALTHY_POSITION");
    }

    function borrow(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        debtBalance[msg.sender] += amount;
        totalDebt += amount;
        require(isHealthy(msg.sender), "UNHEALTHY_POSITION");
        require(asset.transfer(msg.sender, amount), "BORROW_TRANSFER_FAILED");
    }

    function repay(uint256 amount) external {
        require(amount > 0 && debtBalance[msg.sender] >= amount, "INVALID_REPAY");
        require(asset.transferFrom(msg.sender, address(this), amount), "REPAY_TRANSFER_FAILED");
        debtBalance[msg.sender] -= amount;
        totalDebt -= amount;
    }

    function withdrawCollateral(uint256 amount) external {
        require(amount > 0 && collateralBalance[msg.sender] >= amount, "INVALID_WITHDRAW");
        collateralBalance[msg.sender] -= amount;
        totalCollateral -= amount;
        require(isHealthy(msg.sender), "UNHEALTHY_POSITION");
        require(asset.transfer(msg.sender, amount), "WITHDRAW_TRANSFER_FAILED");
    }

    function contributeToReserve(uint256 amount) external {
        require(amount > 0 && collateralBalance[msg.sender] >= amount, "INVALID_CONTRIBUTION");
        collateralBalance[msg.sender] -= amount;
        totalCollateral -= amount;
        protocolReserve += amount;
    }

    function liquidatePosition(address borrower, uint256 assumeDebt) external {
        require(borrower != msg.sender, "SELF_LIQUIDATION_FORBIDDEN");
        require(!isHealthy(borrower), "BORROWER_HEALTHY");
        require(assumeDebt > 0 && assumeDebt <= debtBalance[borrower], "INVALID_ASSUME_DEBT");

        uint256 seizeCollateral = (assumeDebt * LIQ_BONUS_BPS) / BPS_DENOM;
        require(seizeCollateral <= collateralBalance[borrower], "EXCEEDS_BORROWER_COLLATERAL");

        debtBalance[borrower] -= assumeDebt;
        debtBalance[msg.sender] += assumeDebt;

        collateralBalance[borrower] -= seizeCollateral;
        collateralBalance[msg.sender] += seizeCollateral;

        require(isHealthy(msg.sender), "LIQUIDATOR_UNHEALTHY");
    }
}
