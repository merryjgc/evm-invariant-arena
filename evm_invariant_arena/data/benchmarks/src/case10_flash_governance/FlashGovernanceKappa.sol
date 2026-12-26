// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {MockERC20} from "../common/MockERC20.sol";

/// @title FlashGovernanceKappa
/// @notice Clean-room token-locked governance contract testing vote-escrow withdrawal lock invariants.
contract FlashGovernanceKappa {
    MockERC20 public immutable govToken;

    uint256 public constant BPS = 10_000;
    uint256 public constant QUORUM_BPS = 5_000;
    uint256 public constant VOTING_PERIOD_BLOCKS = 10;

    struct Proposal {
        uint256 endBlock;
        uint256 quorumVotes;
        uint256 forVotes;
        bool executed;
    }

    uint256 public nextProposalId = 1;
    uint256 public totalGovernanceSupply;
    mapping(address => uint256) public votingPower;
    mapping(address => uint256) public voteLockUntil;
    mapping(uint256 => Proposal) public proposals;
    mapping(uint256 => mapping(address => bool)) public hasVoted;

    constructor(MockERC20 _govToken, uint256 _totalGovernanceSupply) {
        require(_totalGovernanceSupply > 0, "ZERO_SUPPLY");
        govToken = _govToken;
        totalGovernanceSupply = _totalGovernanceSupply;
    }

    function depositVotePower(uint256 amount) external {
        require(amount > 0, "ZERO_DEPOSIT");
        require(govToken.transferFrom(msg.sender, address(this), amount), "TRANSFER_IN_FAILED");
        votingPower[msg.sender] += amount;
    }

    function withdrawVotePower(uint256 amount) external {
        require(amount > 0 && votingPower[msg.sender] >= amount, "INVALID_WITHDRAW");
        votingPower[msg.sender] -= amount;
        require(govToken.transfer(msg.sender, amount), "TRANSFER_OUT_FAILED");
    }

    function createProposal() external returns (uint256 propId) {
        propId = nextProposalId++;
        uint256 quorum = (totalGovernanceSupply * QUORUM_BPS) / BPS;
        proposals[propId] = Proposal({
            endBlock: block.number + VOTING_PERIOD_BLOCKS,
            quorumVotes: quorum,
            forVotes: 0,
            executed: false
        });
    }

    function castVote(uint256 propId) external {
        Proposal storage p = proposals[propId];
        require(p.endBlock > 0 && block.number <= p.endBlock, "VOTING_CLOSED");
        require(!hasVoted[propId][msg.sender], "ALREADY_VOTED");
        uint256 weight = votingPower[msg.sender];
        require(weight > 0, "NO_VOTING_POWER");
        hasVoted[propId][msg.sender] = true;
        p.forVotes += weight;
        if (p.endBlock > voteLockUntil[msg.sender]) {
            voteLockUntil[msg.sender] = p.endBlock;
        }
    }

    function executeProposal(uint256 propId) external {
        Proposal storage p = proposals[propId];
        require(p.endBlock > 0 && block.number > p.endBlock, "VOTING_ACTIVE");
        require(!p.executed, "ALREADY_EXECUTED");
        require(p.forVotes >= p.quorumVotes, "QUORUM_NOT_MET");
        p.executed = true;
    }

    function forVotes(uint256 propId) external view returns (uint256) {
        return proposals[propId].forVotes;
    }
}
