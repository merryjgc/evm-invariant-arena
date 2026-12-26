// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title PermitVaultPi
/// @notice Clean-room voucher custody vault modeling canonical nonce vs. malleable witness replay invariants.
contract PermitVaultPi {
    MockERC20 public immutable asset;

    uint256 public constant MAX_VOUCHER_AMOUNT = 5_000e18;

    mapping(address => uint256) public depositedOf;
    mapping(address => mapping(uint256 => uint256)) public authorizedVoucherAmount;
    mapping(bytes32 => bool) public consumedWitness;
    mapping(address => mapping(uint256 => bool)) public usedNonce;
    mapping(address => uint256) public claimedOf;

    constructor(MockERC20 _asset) {
        asset = _asset;
    }

    function deposit(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(asset.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        depositedOf[msg.sender] += amount;
    }

    function authorizeVoucher(uint256 nonce, uint256 amount) external {
        require(amount > 0 && amount <= MAX_VOUCHER_AMOUNT, "INVALID_AMOUNT");
        require(authorizedVoucherAmount[msg.sender][nonce] == 0, "VOUCHER_EXISTS");
        authorizedVoucherAmount[msg.sender][nonce] = amount;
    }

    function redeemVoucher(address owner, uint256 amount, uint256 nonce, uint8 witnessVariant) external {
        require(witnessVariant == 27 || witnessVariant == 28, "INVALID_VARIANT");
        require(amount > 0 && amount <= MAX_VOUCHER_AMOUNT, "INVALID_AMOUNT");
        require(authorizedVoucherAmount[owner][nonce] == amount, "UNAPPROVED_VOUCHER");
        require(depositedOf[owner] >= amount, "INSUFFICIENT_DEPOSIT");
        bytes32 witnessKey = keccak256(abi.encode(owner, amount, nonce, witnessVariant));
        require(!consumedWitness[witnessKey], "WITNESS_CONSUMED");
        consumedWitness[witnessKey] = true;
        depositedOf[owner] -= amount;
        claimedOf[msg.sender] += amount;
        require(asset.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }
}
