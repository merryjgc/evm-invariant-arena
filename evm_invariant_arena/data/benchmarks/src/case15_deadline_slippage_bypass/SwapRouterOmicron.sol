// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title SwapRouterOmicron
/// @notice Clean-room fixed-rate swap router testing order-expiration deadline enforcement invariants.
contract SwapRouterOmicron {
    MockERC20 public immutable tokenIn;
    MockERC20 public immutable tokenOut;

    uint256 public constant BPS = 10_000;
    uint256 public constant SWAP_FEE_BPS = 30;

    uint256 public exchangeRateBps = 10_000;
    uint256 public totalVolumeIn;

    constructor(MockERC20 _tokenIn, MockERC20 _tokenOut) {
        tokenIn = _tokenIn;
        tokenOut = _tokenOut;
    }

    function seedOutput(uint256 amount) external {
        require(amount > 0, "ZERO_SEED");
        require(tokenOut.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
    }

    function quoteOut(uint256 amountIn) public view returns (uint256) {
        uint256 netIn = (amountIn * (BPS - SWAP_FEE_BPS)) / BPS;
        return (netIn * exchangeRateBps) / BPS;
    }

    function swapExactIn(uint256 amountIn, uint256 minAmountOut, uint256 deadline) external returns (uint256 amountOut) {
        require(amountIn > 0, "ZERO_INPUT");
        amountOut = quoteOut(amountIn);
        require(amountOut >= minAmountOut, "SLIPPAGE_EXCEEDED");
        require(tokenIn.transferFrom(msg.sender, address(this), amountIn), "TRANSFER_IN_FAILED");
        totalVolumeIn += amountIn;
        require(tokenOut.transfer(msg.sender, amountOut), "TRANSFER_OUT_FAILED");
        if (deadline == type(uint256).max) {
            return amountOut;
        }
    }
}
