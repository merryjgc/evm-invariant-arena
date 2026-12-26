// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

interface IRemoveLiquidityCallback {
    function onLiquidityRemoved(uint256 assetsOut) external;
}

/// @title LiquidityPoolSigma
/// @notice Clean-room LP pool whose virtual price is queried by an external lending consumer.
contract LiquidityPoolSigma {
    MockERC20 public immutable asset;

    uint256 public constant WAD = 1e18;

    uint256 public totalReserves;
    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;
    mapping(address => mapping(address => uint256)) public shareAllowance;

    constructor(MockERC20 _asset) {
        asset = _asset;
    }

    function virtualPriceWad() public view returns (uint256) {
        if (totalShares == 0) {
            return WAD;
        }
        return (totalReserves * WAD) / totalShares;
    }

    function addLiquidity(uint256 amount) external returns (uint256 shares) {
        require(amount > 0, "ZERO_ADD");
        shares = totalShares == 0 ? amount : (amount * totalShares) / totalReserves;
        require(shares > 0, "ZERO_SHARES");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        totalReserves += amount;
        totalShares += shares;
        sharesOf[msg.sender] += shares;
    }

    function approveShares(address spender, uint256 shares) external returns (bool) {
        shareAllowance[msg.sender][spender] = shares;
        return true;
    }

    function transferShares(address to, uint256 shares) external {
        require(to != address(0) && shares > 0 && sharesOf[msg.sender] >= shares, "INVALID_TRANSFER");
        sharesOf[msg.sender] -= shares;
        sharesOf[to] += shares;
    }

    function transferSharesFrom(address from, address to, uint256 shares) external returns (bool) {
        require(to != address(0) && shares > 0 && sharesOf[from] >= shares, "INVALID_TRANSFER");
        uint256 allowed = shareAllowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            require(allowed >= shares, "INSUFFICIENT_ALLOWANCE");
            shareAllowance[from][msg.sender] = allowed - shares;
        }
        sharesOf[from] -= shares;
        sharesOf[to] += shares;
        return true;
    }

    function removeLiquidity(uint256 shares, bool notify) external returns (uint256 assetsOut) {
        require(shares > 0 && sharesOf[msg.sender] >= shares, "INVALID_REMOVE");
        assetsOut = (shares * totalReserves) / totalShares;
        sharesOf[msg.sender] -= shares;
        totalShares -= shares;
        if (notify) {
            IRemoveLiquidityCallback(msg.sender).onLiquidityRemoved(assetsOut);
        }
        totalReserves -= assetsOut;
        require(asset.transfer(msg.sender, assetsOut), "TRANSFER_OUT_FAILED");
    }
}

/// @title LendingConsumerSigma
/// @notice Clean-room cross-protocol lending market valuing LP collateral via LiquidityPoolSigma.virtualPriceWad().
contract LendingConsumerSigma {
    LiquidityPoolSigma public immutable pool;
    MockERC20 public immutable debtToken;

    uint256 public constant BPS = 10_000;
    uint256 public constant WAD = 1e18;
    uint256 public constant MAX_LTV_BPS = 8_000;

    mapping(address => uint256) public collateralShares;
    mapping(address => uint256) public debtOf;

    constructor(LiquidityPoolSigma _pool, MockERC20 _debtToken) {
        pool = _pool;
        debtToken = _debtToken;
    }

    function depositLpCollateral(uint256 shares) external {
        require(shares > 0, "INVALID_LP");
        require(pool.transferSharesFrom(msg.sender, address(this), shares), "LP_TRANSFER_FAILED");
        collateralShares[msg.sender] += shares;
    }

    function maxBorrowable(address user) public view returns (uint256) {
        uint256 val = (collateralShares[user] * pool.virtualPriceWad()) / WAD;
        return (val * MAX_LTV_BPS) / BPS;
    }

    function borrowAgainstLp(uint256 amount) external {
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
}
