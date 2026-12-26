// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title YieldVaultUpsilon
/// @notice Clean-room yield vault supporting strategy drawdown accounting.
contract YieldVaultUpsilon {
    MockERC20 public immutable asset;
    address public immutable lossManager;

    uint256 public totalAssets;
    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;
    mapping(address => mapping(address => uint256)) public shareAllowance;

    constructor(MockERC20 _asset, address _lossManager) {
        require(_lossManager != address(0), "ZERO_MANAGER");
        asset = _asset;
        lossManager = _lossManager;
    }

    function convertToAssets(uint256 shares) public view returns (uint256) {
        if (totalShares == 0) {
            return shares;
        }
        return (shares * totalAssets) / totalShares;
    }

    function deposit(uint256 assets) external returns (uint256 shares) {
        require(assets > 0, "ZERO_ASSETS");
        shares = totalShares == 0 ? assets : (assets * totalShares) / totalAssets;
        require(shares > 0, "ZERO_SHARES");
        require(asset.transferFrom(msg.sender, address(this), assets), "TRANSFER_IN_FAILED");
        totalAssets += assets;
        totalShares += shares;
        sharesOf[msg.sender] += shares;
    }

    function recordDrawdown(uint256 loss) external {
        require(msg.sender == lossManager, "ONLY_MANAGER");
        require(loss > 0 && loss < totalAssets, "INVALID_LOSS");
        totalAssets -= loss;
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
}

/// @title CreditMarketUpsilon
/// @notice Clean-room cross-protocol credit market accepting YieldVaultUpsilon shares as collateral.
contract CreditMarketUpsilon {
    YieldVaultUpsilon public immutable vault;
    MockERC20 public immutable debtToken;

    uint256 public constant BPS = 10_000;
    uint256 public constant COLLATERAL_LTV_BPS = 7_500;

    mapping(address => uint256) public collateralShares;
    mapping(address => uint256) public cachedCollateralValue;
    mapping(address => uint256) public debtOf;

    constructor(YieldVaultUpsilon _vault, MockERC20 _debtToken) {
        vault = _vault;
        debtToken = _debtToken;
    }

    function depositVaultShares(uint256 shares) external {
        require(shares > 0, "INVALID_SHARES");
        require(vault.transferSharesFrom(msg.sender, address(this), shares), "SHARE_TRANSFER_FAILED");
        collateralShares[msg.sender] += shares;
        cachedCollateralValue[msg.sender] += vault.convertToAssets(shares);
    }

    function maxBorrowable(address user) public view returns (uint256) {
        return (cachedCollateralValue[user] * COLLATERAL_LTV_BPS) / BPS;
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
}
