// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title TrancheWaterfallEta
/// @notice Clean-room senior/junior first-loss waterfall reserve vault for defensive formal verification.
contract TrancheWaterfallEta {
    MockERC20 public immutable asset;
    address public immutable riskOracle;

    uint256 public constant BPS = 10_000;
    uint256 public constant MIN_JUNIOR_BUFFER_BPS = 2_000;

    uint256 public seniorPrincipal;
    uint256 public juniorPrincipal;
    uint256 public pendingLoss;

    mapping(address => uint256) public seniorDeposits;
    mapping(address => uint256) public juniorDeposits;

    constructor(MockERC20 _asset, address _riskOracle) {
        require(_riskOracle != address(0), "ZERO_ORACLE");
        asset = _asset;
        riskOracle = _riskOracle;
    }

    function depositSenior(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        seniorDeposits[msg.sender] += amount;
        seniorPrincipal += amount;
    }

    function depositJunior(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        juniorDeposits[msg.sender] += amount;
        juniorPrincipal += amount;
    }

    function reportLoss(uint256 lossAmount) external {
        require(msg.sender == riskOracle, "ONLY_ORACLE");
        require(lossAmount > 0 && pendingLoss + lossAmount <= seniorPrincipal + juniorPrincipal, "INVALID_LOSS");
        pendingLoss += lossAmount;
    }

    function settleLoss() public {
        uint256 loss = pendingLoss;
        if (loss == 0) {
            return;
        }
        pendingLoss = 0;
        if (loss <= juniorPrincipal) {
            juniorPrincipal -= loss;
        } else {
            uint256 overflowLoss = loss - juniorPrincipal;
            juniorPrincipal = 0;
            seniorPrincipal -= overflowLoss;
        }
    }

    function withdrawJunior(uint256 amount) external {
        require(amount > 0 && juniorDeposits[msg.sender] >= amount && amount <= juniorPrincipal, "INVALID_JUNIOR_WITHDRAW");
        juniorDeposits[msg.sender] -= amount;
        juniorPrincipal -= amount;
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }

    function withdrawSenior(uint256 amount) external {
        require(pendingLoss == 0, "UNSETTLED_LOSS");
        require(amount > 0 && seniorDeposits[msg.sender] >= amount && amount <= seniorPrincipal, "INVALID_SENIOR_WITHDRAW");
        seniorDeposits[msg.sender] -= amount;
        seniorPrincipal -= amount;
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
