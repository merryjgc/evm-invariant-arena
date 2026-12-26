// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title BridgeReplayLambda
/// @notice Clean-room cross-chain packet receiver testing destination chain-domain binding invariants.
contract BridgeReplayLambda {
    MockERC20 public immutable reserveToken;
    address public immutable relayer;

    uint256 public constant LOCAL_CHAIN_ID = 8453;

    mapping(bytes32 => bool) public verifiedPackets;
    mapping(bytes32 => bool) public consumedPackets;
    mapping(address => uint256) public mintedBalance;

    constructor(MockERC20 _reserveToken, address _relayer) {
        require(_relayer != address(0), "ZERO_RELAYER");
        reserveToken = _reserveToken;
        relayer = _relayer;
    }

    function computePacketId(
        uint256 srcChainId,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint256 nonce
    ) public pure returns (bytes32) {
        return keccak256(abi.encode(srcChainId, dstChainId, recipient, amount, nonce));
    }

    function deliverPacket(
        uint256 srcChainId,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint256 nonce
    ) external returns (bytes32 packetId) {
        require(msg.sender == relayer, "ONLY_RELAYER");
        require(recipient != address(0) && amount > 0, "INVALID_PACKET");
        packetId = computePacketId(srcChainId, dstChainId, recipient, amount, nonce);
        verifiedPackets[packetId] = true;
    }

    function claimBridged(
        uint256 srcChainId,
        uint256 dstChainId,
        address recipient,
        uint256 amount,
        uint256 nonce
    ) external {
        bytes32 packetId = computePacketId(srcChainId, dstChainId, recipient, amount, nonce);
        require(verifiedPackets[packetId], "PACKET_NOT_VERIFIED");
        require(!consumedPackets[packetId], "PACKET_CONSUMED");
        consumedPackets[packetId] = true;
        mintedBalance[recipient] += amount;
        require(reserveToken.transfer(recipient, amount), "TRANSFER_OUT_FAILED");
    }
}
