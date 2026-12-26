// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title RateLimitMu
/// @notice Clean-room rolling-window withdrawal rate limiter testing decay-checkpoint preservation invariants.
contract RateLimitMu {
    MockERC20 public immutable asset;

    uint256 public constant DEFAULT_WINDOW_CAP = 10_000e18;
    uint256 public constant DEFAULT_WINDOW_DURATION = 3_600;

    uint256 public immutable windowCap;
    uint256 public immutable windowDuration;
    uint256 public amountInFlight;
    uint256 public lastUpdated;
    uint256 public totalWithdrawn;

    constructor(MockERC20 _asset) {
        asset = _asset;
        windowCap = DEFAULT_WINDOW_CAP;
        windowDuration = DEFAULT_WINDOW_DURATION;
        lastUpdated = block.timestamp;
    }

    function seedPool(uint256 amount) external {
        require(amount > 0, "ZERO_SEED");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
    }

    function currentInFlight() public view returns (uint256) {
        if (block.timestamp <= lastUpdated) {
            return amountInFlight;
        }
        uint256 elapsed = block.timestamp - lastUpdated;
        if (elapsed >= windowDuration) {
            return 0;
        }
        uint256 decay = (windowCap * elapsed) / windowDuration;
        return amountInFlight > decay ? amountInFlight - decay : 0;
    }

    function syncRateLimit() external {
        if (block.timestamp > lastUpdated) {
            amountInFlight = 0;
            lastUpdated = block.timestamp;
        }
    }

    function withdrawWithRateLimit(uint256 amount) external {
        require(amount > 0, "ZERO_WITHDRAW");
        uint256 inFlight = currentInFlight();
        require(inFlight + amount <= windowCap, "RATE_LIMIT_EXCEEDED");
        amountInFlight = inFlight + amount;
        lastUpdated = block.timestamp;
        totalWithdrawn += amount;
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
