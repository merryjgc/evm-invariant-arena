// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title VaultInflationXi
/// @notice Clean-room share vault testing first-depositor donation inflation and zero-share mint invariants.
contract VaultInflationXi {
    MockERC20 public immutable asset;

    uint256 public constant MIN_FIRST_DEPOSIT = 1_000;

    uint256 public totalShares;
    mapping(address => uint256) public sharesOf;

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

    function deposit(uint256 assets) external returns (uint256 shares) {
        require(assets > 0, "ZERO_ASSETS");
        uint256 supply = totalShares;
        uint256 pool = totalAssets();
        if (supply == 0) {
            require(assets >= MIN_FIRST_DEPOSIT, "BELOW_MIN_FIRST");
            shares = assets;
        } else {
            shares = (assets * supply) / pool;
        }
        require(asset.transferFrom(msg.sender, address(this), assets), "TRANSFER_IN_FAILED");
        sharesOf[msg.sender] += shares;
        totalShares += shares;
    }

    function redeem(uint256 shares) external returns (uint256 assets) {
        require(shares > 0 && sharesOf[msg.sender] >= shares, "INVALID_SHARES");
        assets = (shares * totalAssets()) / totalShares;
        sharesOf[msg.sender] -= shares;
        totalShares -= shares;
        require(asset.transfer(msg.sender, assets), "TRANSFER_OUT_FAILED");
    }
}
