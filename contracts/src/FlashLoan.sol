// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/// @title FlashLoan — Minimal flash loan pool with fee
/// @notice Deposit liquidity, earn fees from flash loans. Borrowers must repay + fee in same tx.
interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

interface IFlashBorrower {
    function onFlashLoan(address initiator, address token, uint256 amount, uint256 fee, bytes calldata data) external;
}

contract FlashLoan {
    uint256 public constant FEE_BPS = 9; // 0.09% fee
    uint256 public constant BPS = 10000;

    address public owner;
    mapping(address => bool) public supportedTokens;
    mapping(address => mapping(address => uint256)) public deposits; // token => user => amount
    mapping(address => uint256) public totalDeposits;
    mapping(address => uint256) public totalFees;

    bool private _locked;

    event Deposit(address indexed token, address indexed user, uint256 amount);
    event Withdraw(address indexed token, address indexed user, uint256 amount);
    event FlashLoanExecuted(address indexed token, address indexed borrower, uint256 amount, uint256 fee);
    event TokenAdded(address indexed token);
    event TokenRemoved(address indexed token);
    event FeesCollected(address indexed token, address indexed to, uint256 amount);
    event OwnerTransferred(address indexed oldOwner, address indexed newOwner);

    modifier onlyOwner() {
        require(msg.sender == owner, "not owner");
        _;
    }

    modifier noReentrant() {
        require(!_locked, "reentrant");
        _locked = true;
        _;
        _locked = false;
    }

    constructor() {
        owner = msg.sender;
    }

    // ─── Liquidity ───────────────────────────────────────────────────

    function deposit(address _token, uint256 _amount) external {
        require(supportedTokens[_token], "unsupported token");
        require(_amount > 0, "zero amount");

        deposits[_token][msg.sender] += _amount;
        totalDeposits[_token] += _amount;

        require(IERC20(_token).transferFrom(msg.sender, address(this), _amount), "transfer failed");
        emit Deposit(_token, msg.sender, _amount);
    }

    function withdraw(address _token, uint256 _amount) external {
        require(_amount > 0, "zero amount");
        require(deposits[_token][msg.sender] >= _amount, "insufficient deposit");

        deposits[_token][msg.sender] -= _amount;
        totalDeposits[_token] -= _amount;

        require(IERC20(_token).transfer(msg.sender, _amount), "transfer failed");
        emit Withdraw(_token, msg.sender, _amount);
    }

    // ─── Flash Loan ──────────────────────────────────────────────────

    function flashLoan(
        address _token,
        uint256 _amount,
        bytes calldata _data
    ) external noReentrant {
        require(supportedTokens[_token], "unsupported token");
        require(_amount > 0, "zero amount");

        uint256 balanceBefore = IERC20(_token).balanceOf(address(this));
        require(balanceBefore >= _amount, "insufficient liquidity");

        uint256 fee = (_amount * FEE_BPS) / BPS;
        if (fee == 0) fee = 1; // minimum 1 wei fee

        require(IERC20(_token).transfer(msg.sender, _amount), "loan transfer failed");

        IFlashBorrower(msg.sender).onFlashLoan(msg.sender, _token, _amount, fee, _data);

        uint256 balanceAfter = IERC20(_token).balanceOf(address(this));
        require(balanceAfter >= balanceBefore + fee, "not repaid");

        totalFees[_token] += fee;
        emit FlashLoanExecuted(_token, msg.sender, _amount, fee);
    }

    function maxFlashLoan(address _token) external view returns (uint256) {
        if (!supportedTokens[_token]) return 0;
        return IERC20(_token).balanceOf(address(this));
    }

    function flashFee(uint256 _amount) external pure returns (uint256) {
        uint256 fee = (_amount * FEE_BPS) / BPS;
        return fee == 0 ? 1 : fee;
    }

    // ─── Admin ───────────────────────────────────────────────────────

    function addToken(address _token) external onlyOwner {
        require(_token != address(0), "zero address");
        require(!supportedTokens[_token], "already supported");
        supportedTokens[_token] = true;
        emit TokenAdded(_token);
    }

    function removeToken(address _token) external onlyOwner {
        require(supportedTokens[_token], "not supported");
        supportedTokens[_token] = false;
        emit TokenRemoved(_token);
    }

    function collectFees(address _token, address _to) external onlyOwner {
        uint256 fees = totalFees[_token];
        require(fees > 0, "no fees");
        totalFees[_token] = 0;
        require(IERC20(_token).transfer(_to, fees), "transfer failed");
        emit FeesCollected(_token, _to, fees);
    }

    function transferOwnership(address _newOwner) external onlyOwner {
        require(_newOwner != address(0), "zero address");
        emit OwnerTransferred(owner, _newOwner);
        owner = _newOwner;
    }
}
