// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

/// @title FeeMockERC20
/// @notice Self-contained read-only fee-on-transfer ERC20 mock for clean-room balance-delta accounting tests.
contract FeeMockERC20 {
    uint256 public constant BPS = 10_000;
    uint256 public immutable feeBps;
    address public immutable minter;
    address public immutable feeCollector;

    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor(uint256 _feeBps, address _feeCollector) {
        require(_feeBps <= 2_000, "FEE_TOO_HIGH");
        feeBps = _feeBps;
        minter = msg.sender;
        feeCollector = _feeCollector;
    }

    function mint(address to, uint256 amount) external {
        require(msg.sender == minter, "ONLY_MINTER");
        balanceOf[to] += amount;
    }

    function approve(address spender, uint256 amount) external returns (bool) {
        allowance[msg.sender][spender] = amount;
        return true;
    }

    function transfer(address to, uint256 amount) external returns (bool) {
        return _move(msg.sender, to, amount, false);
    }

    function transferFrom(address from, address to, uint256 amount) external returns (bool) {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            require(allowed >= amount, "INSUFFICIENT_ALLOWANCE");
            allowance[from][msg.sender] = allowed - amount;
        }
        return _move(from, to, amount, true);
    }

    function _move(address from, address to, uint256 amount, bool applyFee) internal returns (bool) {
        require(balanceOf[from] >= amount, "INSUFFICIENT_BALANCE");
        balanceOf[from] -= amount;
        uint256 fee = applyFee && feeBps > 0 ? (amount * feeBps) / BPS : 0;
        if (fee > 0 && feeCollector != address(0)) {
            balanceOf[feeCollector] += fee;
        }
        balanceOf[to] += (amount - fee);
        return true;
    }
}
