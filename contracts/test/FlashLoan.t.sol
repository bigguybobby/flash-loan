// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "forge-std/Test.sol";
import "../src/FlashLoan.sol";

contract MockERC20 {
    string public name;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;
    constructor(string memory _n) { name = _n; }
    function mint(address to, uint256 a) external { balanceOf[to] += a; }
    function approve(address s, uint256 a) external returns (bool) { allowance[msg.sender][s] = a; return true; }
    function transfer(address to, uint256 a) external returns (bool) {
        require(balanceOf[msg.sender] >= a); balanceOf[msg.sender] -= a; balanceOf[to] += a; return true;
    }
    function transferFrom(address f, address t, uint256 a) external returns (bool) {
        require(balanceOf[f] >= a && allowance[f][msg.sender] >= a);
        allowance[f][msg.sender] -= a; balanceOf[f] -= a; balanceOf[t] += a; return true;
    }
}

contract GoodBorrower is IFlashBorrower {
    function onFlashLoan(address, address token, uint256 amount, uint256 fee, bytes calldata) external override {
        // Repay: amount + fee
        IERC20(token).transfer(msg.sender, amount + fee);
    }
    function execute(FlashLoan pool, address token, uint256 amount) external {
        pool.flashLoan(token, amount, "");
    }
}

contract BadBorrower is IFlashBorrower {
    function onFlashLoan(address, address, uint256, uint256, bytes calldata) external override {
        // Don't repay
    }
    function execute(FlashLoan pool, address token, uint256 amount) external {
        pool.flashLoan(token, amount, "");
    }
}

contract PartialBorrower is IFlashBorrower {
    function onFlashLoan(address, address token, uint256 amount, uint256, bytes calldata) external override {
        // Repay only principal, no fee
        IERC20(token).transfer(msg.sender, amount);
    }
    function execute(FlashLoan pool, address token, uint256 amount) external {
        pool.flashLoan(token, amount, "");
    }
}

contract ReentrantBorrower is IFlashBorrower {
    FlashLoan public pool;
    address public token;
    bool public attacked;
    function onFlashLoan(address, address _token, uint256 amount, uint256 fee, bytes calldata) external override {
        if (!attacked) {
            attacked = true;
            pool.flashLoan(_token, amount, "");
        }
        IERC20(_token).transfer(msg.sender, amount + fee);
    }
    function execute(FlashLoan _pool, address _token, uint256 amount) external {
        pool = _pool;
        token = _token;
        _pool.flashLoan(_token, amount, "");
    }
}

contract FlashLoanTest is Test {
    FlashLoan fl;
    MockERC20 tokenA;
    MockERC20 tokenB;
    address alice = makeAddr("alice");
    address bob = makeAddr("bob");

    function setUp() public {
        fl = new FlashLoan();
        tokenA = new MockERC20("TKA");
        tokenB = new MockERC20("TKB");

        fl.addToken(address(tokenA));

        // Give alice tokens and approve
        tokenA.mint(alice, 10_000e18);
        vm.prank(alice);
        tokenA.approve(address(fl), type(uint256).max);
    }

    // ─── Constructor ─────────────────────────────────────────────────

    function test_constructor() public view {
        assertEq(fl.owner(), address(this));
        assertEq(fl.FEE_BPS(), 9);
    }

    // ─── Add/Remove Token ────────────────────────────────────────────

    function test_addToken() public {
        fl.addToken(address(tokenB));
        assertTrue(fl.supportedTokens(address(tokenB)));
    }

    function test_addToken_zeroAddress() public {
        vm.expectRevert("zero address");
        fl.addToken(address(0));
    }

    function test_addToken_duplicate() public {
        vm.expectRevert("already supported");
        fl.addToken(address(tokenA));
    }

    function test_addToken_notOwner() public {
        vm.prank(alice);
        vm.expectRevert("not owner");
        fl.addToken(address(tokenB));
    }

    function test_removeToken() public {
        fl.removeToken(address(tokenA));
        assertFalse(fl.supportedTokens(address(tokenA)));
    }

    function test_removeToken_notSupported() public {
        vm.expectRevert("not supported");
        fl.removeToken(address(tokenB));
    }

    function test_removeToken_notOwner() public {
        vm.prank(alice);
        vm.expectRevert("not owner");
        fl.removeToken(address(tokenA));
    }

    // ─── Deposit ─────────────────────────────────────────────────────

    function test_deposit() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        assertEq(fl.deposits(address(tokenA), alice), 1000e18);
        assertEq(fl.totalDeposits(address(tokenA)), 1000e18);
        assertEq(tokenA.balanceOf(address(fl)), 1000e18);
    }

    function test_deposit_unsupported() public {
        vm.prank(alice);
        vm.expectRevert("unsupported token");
        fl.deposit(address(tokenB), 100e18);
    }

    function test_deposit_zero() public {
        vm.prank(alice);
        vm.expectRevert("zero amount");
        fl.deposit(address(tokenA), 0);
    }

    // ─── Withdraw ────────────────────────────────────────────────────

    function test_withdraw() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        vm.prank(alice);
        fl.withdraw(address(tokenA), 500e18);

        assertEq(fl.deposits(address(tokenA), alice), 500e18);
        assertEq(tokenA.balanceOf(alice), 9500e18);
    }

    function test_withdraw_zero() public {
        vm.prank(alice);
        vm.expectRevert("zero amount");
        fl.withdraw(address(tokenA), 0);
    }

    function test_withdraw_insufficient() public {
        vm.prank(alice);
        vm.expectRevert("insufficient deposit");
        fl.withdraw(address(tokenA), 100e18);
    }

    // ─── Flash Loan ──────────────────────────────────────────────────

    function test_flashLoan() public {
        // Deposit liquidity
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        // Create borrower with extra tokens for fee
        GoodBorrower borrower = new GoodBorrower();
        tokenA.mint(address(borrower), 10e18); // for fee

        borrower.execute(fl, address(tokenA), 1000e18);

        // Fee = 1000e18 * 9 / 10000 = 0.9e18
        uint256 expectedFee = (1000e18 * 9) / 10000;
        assertEq(fl.totalFees(address(tokenA)), expectedFee);
        assertEq(tokenA.balanceOf(address(fl)), 1000e18 + expectedFee);
    }

    function test_flashLoan_notRepaid() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        BadBorrower borrower = new BadBorrower();
        vm.expectRevert("not repaid");
        borrower.execute(fl, address(tokenA), 1000e18);
    }

    function test_flashLoan_partialRepay() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        PartialBorrower borrower = new PartialBorrower();
        tokenA.mint(address(borrower), 10e18);
        vm.expectRevert("not repaid");
        borrower.execute(fl, address(tokenA), 1000e18);
    }

    function test_flashLoan_reentrant() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        ReentrantBorrower borrower = new ReentrantBorrower();
        tokenA.mint(address(borrower), 100e18);
        vm.expectRevert("reentrant");
        borrower.execute(fl, address(tokenA), 500e18);
    }

    function test_flashLoan_unsupported() public {
        GoodBorrower borrower = new GoodBorrower();
        vm.expectRevert("unsupported token");
        borrower.execute(fl, address(tokenB), 100e18);
    }

    function test_flashLoan_zero() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);
        GoodBorrower borrower = new GoodBorrower();
        vm.expectRevert("zero amount");
        borrower.execute(fl, address(tokenA), 0);
    }

    function test_flashLoan_insufficientLiquidity() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 100e18);
        GoodBorrower borrower = new GoodBorrower();
        vm.expectRevert("insufficient liquidity");
        borrower.execute(fl, address(tokenA), 200e18);
    }

    function test_flashLoan_minimumFee() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        // Borrow tiny amount where fee rounds to 0 → should be 1
        GoodBorrower borrower = new GoodBorrower();
        tokenA.mint(address(borrower), 10);
        borrower.execute(fl, address(tokenA), 100); // 100 * 9 / 10000 = 0 → fee = 1

        assertEq(fl.totalFees(address(tokenA)), 1);
    }

    // ─── View Functions ──────────────────────────────────────────────

    function test_maxFlashLoan() public {
        assertEq(fl.maxFlashLoan(address(tokenA)), 0);

        vm.prank(alice);
        fl.deposit(address(tokenA), 500e18);

        assertEq(fl.maxFlashLoan(address(tokenA)), 500e18);
    }

    function test_maxFlashLoan_unsupported() public {
        assertEq(fl.maxFlashLoan(address(tokenB)), 0);
    }

    function test_flashFee() public view {
        assertEq(fl.flashFee(1000e18), (1000e18 * 9) / 10000);
        assertEq(fl.flashFee(100), 1); // minimum fee
    }

    // ─── Collect Fees ────────────────────────────────────────────────

    function test_collectFees() public {
        vm.prank(alice);
        fl.deposit(address(tokenA), 1000e18);

        GoodBorrower borrower = new GoodBorrower();
        tokenA.mint(address(borrower), 10e18);
        borrower.execute(fl, address(tokenA), 1000e18);

        uint256 fees = fl.totalFees(address(tokenA));
        fl.collectFees(address(tokenA), bob);

        assertEq(tokenA.balanceOf(bob), fees);
        assertEq(fl.totalFees(address(tokenA)), 0);
    }

    function test_collectFees_noFees() public {
        vm.expectRevert("no fees");
        fl.collectFees(address(tokenA), bob);
    }

    function test_collectFees_notOwner() public {
        vm.prank(alice);
        vm.expectRevert("not owner");
        fl.collectFees(address(tokenA), bob);
    }

    // ─── Admin ───────────────────────────────────────────────────────

    function test_transferOwnership() public {
        fl.transferOwnership(alice);
        assertEq(fl.owner(), alice);
    }

    function test_transferOwnership_zero() public {
        vm.expectRevert("zero address");
        fl.transferOwnership(address(0));
    }

    function test_transferOwnership_notOwner() public {
        vm.prank(alice);
        vm.expectRevert("not owner");
        fl.transferOwnership(bob);
    }
}
