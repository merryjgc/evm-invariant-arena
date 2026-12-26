// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "./MockERC20.sol";

interface IFlashBorrower {
    function onFlashLoan(address initiator, address token, uint256 amount, uint256 fee, bytes calldata data) external;
}

contract FlashLender {
    MockERC20 public immutable token;
    uint256 public constant FEE_BPS = 9; // 0.09%

    constructor(MockERC20 _token) {
        token = _token;
    }

    function maxFlashLoan() external view returns (uint256) {
        return token.balanceOf(address(this));
    }

    function flashFee(uint256 amount) public pure returns (uint256) {
        return (amount * FEE_BPS + 9_999) / 10_000;
    }

    function flashLoan(IFlashBorrower receiver, uint256 amount, bytes calldata data) external {
        uint256 balBefore = token.balanceOf(address(this));
        require(amount > 0 && amount <= balBefore, "INVALID_FLASH_AMOUNT");
        uint256 fee = flashFee(amount);

        require(token.transfer(address(receiver), amount), "TRANSFER_FAILED");
        receiver.onFlashLoan(msg.sender, address(token), amount, fee, data);

        uint256 balAfter = token.balanceOf(address(this));
        require(balAfter >= balBefore + fee, "FLASH_LOAN_NOT_REPAID");
    }
}
