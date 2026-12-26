// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

contract VaultAlpha {
    MockERC20 public immutable asset;
    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;
    uint256 public totalPrincipalTracked;

    constructor(MockERC20 _asset) {
        asset = _asset;
    }

    function totalAssets() public view returns (uint256) {
        return asset.balanceOf(address(this));
    }

    function previewDeposit(uint256 assets) public view returns (uint256) {
        uint256 supply = totalShares;
        uint256 pool = totalAssets();
        if (supply == 0 || pool == 0) {
            return assets;
        }
        return (assets * supply) / pool;
    }

    function previewWithdraw(uint256 assets) public view returns (uint256) {
        uint256 supply = totalShares;
        uint256 pool = totalAssets();
        if (supply == 0 || pool == 0) {
            return assets;
        }
        return (assets * supply) / pool;
    }

    function previewRedeem(uint256 shares) public view returns (uint256) {
        uint256 supply = totalShares;
        if (supply == 0) {
            return shares;
        }
        return (shares * totalAssets()) / supply;
    }

    function deposit(uint256 assets) external returns (uint256 shares) {
        require(assets > 0, "ZERO_ASSETS");
        shares = previewDeposit(assets);
        require(shares > 0, "ZERO_SHARES");
        require(asset.transferFrom(msg.sender, address(this), assets), "TRANSFER_IN_FAILED");
        sharesOf[msg.sender] += shares;
        totalShares += shares;
        totalPrincipalTracked += assets;
    }

    function distributeYield(uint256 yieldAssets) external {
        require(yieldAssets > 0 && totalShares > 0, "INVALID_YIELD");
        require(asset.transferFrom(msg.sender, address(this), yieldAssets), "YIELD_TRANSFER_FAILED");
        totalPrincipalTracked += yieldAssets;
    }

    function withdraw(uint256 assets) external returns (uint256 sharesBurned) {
        require(assets > 0, "ZERO_ASSETS");
        require(sharesOf[msg.sender] > 0, "NO_POSITION");
        sharesBurned = previewWithdraw(assets);
        require(sharesOf[msg.sender] >= sharesBurned, "INSUFFICIENT_SHARES");

        sharesOf[msg.sender] -= sharesBurned;
        totalShares -= sharesBurned;
        if (totalPrincipalTracked > assets) {
            totalPrincipalTracked -= assets;
        } else {
            totalPrincipalTracked = 0;
        }

        require(asset.transfer(msg.sender, assets), "TRANSFER_OUT_FAILED");
    }

    function redeem(uint256 shares) external returns (uint256 assetsOut) {
        require(shares > 0, "ZERO_SHARES");
        require(sharesOf[msg.sender] >= shares, "INSUFFICIENT_SHARES");
        assetsOut = previewRedeem(shares);
        require(assetsOut > 0, "ZERO_ASSETS_OUT");

        sharesOf[msg.sender] -= shares;
        totalShares -= shares;
        if (totalPrincipalTracked > assetsOut) {
            totalPrincipalTracked -= assetsOut;
        } else {
            totalPrincipalTracked = 0;
        }

        require(asset.transfer(msg.sender, assetsOut), "TRANSFER_OUT_FAILED");
    }
}
