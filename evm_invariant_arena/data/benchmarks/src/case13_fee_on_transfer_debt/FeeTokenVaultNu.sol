// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {FeeMockERC20} from "../common/FeeMockERC20.sol";

/// @title FeeTokenVaultNu
/// @notice Clean-room custody vault testing balance-delta accounting invariants under fee-on-transfer tokens.
contract FeeTokenVaultNu {
    FeeMockERC20 public immutable token;

    uint256 public constant BPS = 10_000;
    uint256 public constant MAX_SUPPORTED_FEE_BPS = 500;

    uint256 public totalDeposits;
    mapping(address => uint256) public balanceOf;

    constructor(FeeMockERC20 _token) {
        require(_token.feeBps() <= MAX_SUPPORTED_FEE_BPS, "FEE_EXCEEDS_MAX");
        token = _token;
    }

    function deposit(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(token.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        balanceOf[msg.sender] += amount;
        totalDeposits += amount;
    }

    function withdraw(uint256 amount) external {
        require(amount > 0 && balanceOf[msg.sender] >= amount, "INVALID_WITHDRAW");
        balanceOf[msg.sender] -= amount;
        totalDeposits -= amount;
        require(token.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
