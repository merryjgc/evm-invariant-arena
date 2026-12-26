// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

interface ISettlementHook {
    function beforeSettle(bytes32 marketId, address trader, uint256 amount) external returns (bytes4);
}

contract HookPoolBeta {
    struct Market {
        address collateral;
        address referenceAsset;
        address hook;
        uint256 totalLocked;
        bool active;
    }

    MockERC20 public immutable primaryCollateral;
    mapping(bytes32 => Market) public markets;
    mapping(address => bool) public registeredHooks;
    mapping(bytes32 => mapping(address => uint256)) public claimBalances;
    mapping(bytes32 => uint256) public totalClaims;

    constructor(MockERC20 _primaryCollateral) {
        primaryCollateral = _primaryCollateral;
    }

    function computeMarketId(address collateral, address referenceAsset, address hook) public pure returns (bytes32) {
        return keccak256(abi.encode(collateral, referenceAsset, hook));
    }

    function registerMarket(address collateral, address referenceAsset, address hook) external returns (bytes32 marketId) {
        require(collateral != address(0) && referenceAsset != address(0) && hook != address(0), "ZERO_ADDR");
        marketId = computeMarketId(collateral, referenceAsset, hook);
        require(!markets[marketId].active, "ALREADY_REGISTERED");

        markets[marketId] = Market({
            collateral: collateral,
            referenceAsset: referenceAsset,
            hook: hook,
            totalLocked: 0,
            active: true
        });
        registeredHooks[hook] = true;
    }

    function depositCollateral(bytes32 marketId, uint256 amount) external {
        Market storage m = markets[marketId];
        require(m.active && amount > 0, "INVALID_MARKET_OR_AMOUNT");
        require(MockERC20(m.collateral).transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        m.totalLocked += amount;
        claimBalances[marketId][msg.sender] += amount;
        totalClaims[marketId] += amount;
    }

    function settlementHookCallback(
        bytes32 marketId,
        address recipient,
        uint256 creditAmount,
        bytes calldata
    ) external {
        Market storage m = markets[marketId];
        require(m.active, "INACTIVE_MARKET");
        require(registeredHooks[msg.sender], "UNAUTHORIZED_CALLER");
        require(recipient != address(0) && creditAmount > 0, "INVALID_CREDIT");

        claimBalances[marketId][recipient] += creditAmount;
        totalClaims[marketId] += creditAmount;
    }

    function redeemClaim(bytes32 marketId, uint256 amount) external {
        Market storage m = markets[marketId];
        require(m.active && amount > 0, "INVALID_REDEEM");
        require(claimBalances[marketId][msg.sender] >= amount, "INSUFFICIENT_CLAIMS");

        claimBalances[marketId][msg.sender] -= amount;
        totalClaims[marketId] -= amount;
        if (m.totalLocked >= amount) {
            m.totalLocked -= amount;
        } else {
            m.totalLocked = 0;
        }

        require(MockERC20(m.collateral).transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
