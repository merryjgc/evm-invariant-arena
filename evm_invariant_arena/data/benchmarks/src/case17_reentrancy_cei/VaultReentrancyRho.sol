// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

interface IWithdrawHook {
    function onWithdrawReceived(uint256 amount) external;
}

/// @title VaultReentrancyRho
/// @notice Clean-room multi-contract custody vault testing Checks-Effects-Interactions (CEI) callback reentrancy invariants.
contract VaultReentrancyRho {
    MockERC20 public immutable token;

    uint256 public constant MAX_SINGLE_DEPOSIT = 50_000e18;

    uint256 public totalDeposited;
    mapping(address => uint256) public balanceOf;

    constructor(MockERC20 _token) {
        token = _token;
    }

    function deposit(uint256 amount) external {
        require(amount > 0 && amount <= MAX_SINGLE_DEPOSIT, "INVALID_DEPOSIT");
        require(token.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        balanceOf[msg.sender] += amount;
        totalDeposited += amount;
    }

    function withdrawAll(bool notify) external {
        uint256 amt = balanceOf[msg.sender];
        require(amt > 0, "ZERO_BALANCE");
        require(token.transfer(msg.sender, amt), "TRANSFER_OUT_FAILED");
        if (notify) {
            IWithdrawHook(msg.sender).onWithdrawReceived(amt);
        }
        balanceOf[msg.sender] = 0;
        totalDeposited = totalDeposited >= amt ? totalDeposited - amt : 0;
    }
}
