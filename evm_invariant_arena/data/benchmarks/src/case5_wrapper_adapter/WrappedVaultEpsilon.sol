// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

contract WrappedVaultEpsilon {
    MockERC20 public immutable underlying;
    uint256 public totalWrapped;
    mapping(address => uint256) public balanceOf;

    constructor(MockERC20 _underlying) {
        underlying = _underlying;
    }

    function wrap(uint256 amount) external {
        require(amount > 0, "ZERO_AMOUNT");
        require(underlying.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        balanceOf[msg.sender] += amount;
        totalWrapped += amount;
    }

    function unwrap(uint256 amount) external {
        require(amount > 0 && balanceOf[msg.sender] >= amount, "INSUFFICIENT_WRAPPED");
        balanceOf[msg.sender] -= amount;
        totalWrapped -= amount;
        require(underlying.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        require(to != address(0), "ZERO_RECIPIENT");
        require(amount > 0, "ZERO_AMOUNT");
        uint256 senderBal = balanceOf[msg.sender];
        uint256 recipientBal = balanceOf[to];
        require(senderBal >= amount, "INSUFFICIENT_BALANCE");

        balanceOf[msg.sender] = senderBal - amount;
        balanceOf[to] = recipientBal + amount;
        return true;
    }
}
