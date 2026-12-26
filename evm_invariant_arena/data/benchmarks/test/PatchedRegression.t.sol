// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {FeeMockERC20} from "../src/common/FeeMockERC20.sol";
import {VaultAlpha} from "../src/case1_vault/VaultAlpha.sol";
import {HookPoolBeta} from "../src/case2_hooks/HookPoolBeta.sol";
import {LendingGamma} from "../src/case3_lending/LendingGamma.sol";
import {YieldScheduleDelta} from "../src/case4_yield_timing/YieldScheduleDelta.sol";
import {WrappedVaultEpsilon} from "../src/case5_wrapper_adapter/WrappedVaultEpsilon.sol";
import {MultiVenueCreditZeta} from "../src/case6_multi_venue_ltv/MultiVenueCreditZeta.sol";
import {TrancheWaterfallEta} from "../src/case7_tranche_waterfall/TrancheWaterfallEta.sol";
import {QueueLockTheta} from "../src/case8_queue_lock_bypass/QueueLockTheta.sol";
import {OracleDecimalIota} from "../src/case9_oracle_decimal_mismatch/OracleDecimalIota.sol";
import {FlashGovernanceKappa} from "../src/case10_flash_governance/FlashGovernanceKappa.sol";
import {BridgeReplayLambda} from "../src/case11_cross_chain_replay/BridgeReplayLambda.sol";
import {RateLimitMu} from "../src/case12_rate_limit_reset/RateLimitMu.sol";
import {FeeTokenVaultNu} from "../src/case13_fee_on_transfer_debt/FeeTokenVaultNu.sol";
import {VaultInflationXi} from "../src/case14_erc4626_inflation/VaultInflationXi.sol";
import {SwapRouterOmicron} from "../src/case15_deadline_slippage_bypass/SwapRouterOmicron.sol";
import {PermitVaultPi} from "../src/case16_signature_malleability/PermitVaultPi.sol";
import {IWithdrawHook, VaultReentrancyRho} from "../src/case17_reentrancy_cei/VaultReentrancyRho.sol";
import {IRemoveLiquidityCallback, LiquidityPoolSigma, LendingConsumerSigma} from "../src/case18_read_only_reentrancy/LpOracleSigma.sol";
import {IBatchCallback, TransientGuardTau} from "../src/case19_transient_lock_clear/TransientGuardTau.sol";
import {YieldVaultUpsilon, CreditMarketUpsilon} from "../src/case20_cross_protocol_stale_share/VaultCollateralUpsilon.sol";

contract RegWithdrawProbe is IWithdrawHook {
    VaultReentrancyRho public immutable vault;
    bool public entered;
    uint256 public calls;

    constructor(VaultReentrancyRho _vault) {
        vault = _vault;
    }

    function execute(MockERC20 token, uint256 amount) external {
        token.approve(address(vault), amount);
        vault.deposit(amount);
        vault.withdrawAll(true);
    }

    function onWithdrawReceived(uint256) external override {
        calls += 1;
        if (!entered) {
            entered = true;
            try vault.withdrawAll(false) {} catch {}
        }
    }
}

contract RegLiquidityProbe is IRemoveLiquidityCallback {
    LiquidityPoolSigma public immutable pool;
    LendingConsumerSigma public immutable lending;
    uint256 public calls;
    uint256 public observedVp;
    bool public vpReadable;

    constructor(LiquidityPoolSigma _pool, LendingConsumerSigma _lending) {
        pool = _pool;
        lending = _lending;
    }

    function execute(MockERC20 asset, uint256 borrowAmt) external {
        asset.approve(address(pool), 6_000e18);
        pool.addLiquidity(6_000e18);
        pool.approveShares(address(lending), 1_000e18);
        lending.depositLpCollateral(1_000e18);
        pool.removeLiquidity(5_000e18, true);
        if (borrowAmt > 0) {
            try lending.borrowAgainstLp(borrowAmt) {} catch {}
        }
    }

    function onLiquidityRemoved(uint256) external override {
        calls += 1;
        try pool.virtualPriceWad() returns (uint256 vp) {
            vpReadable = true;
            observedVp = vp;
        } catch {}
        try lending.borrowAgainstLp(1_500e18) {} catch {}
    }
}

contract RegBatchProbe is IBatchCallback {
    TransientGuardTau public immutable vault;
    bool public entered;
    uint256 public calls;

    constructor(TransientGuardTau _vault) {
        vault = _vault;
    }

    function execute(MockERC20 token, uint256 amount) external {
        token.approve(address(vault), amount);
        vault.deposit(amount);
        vault.executeProtectedWithdraw(amount, true);
    }

    function onBatchStep(uint256 amount) external override {
        calls += 1;
        if (!entered) {
            entered = true;
            try vault.syncFeeAccounting() {} catch {}
            try vault.executeProtectedWithdraw(amount, false) {} catch {}
        }
    }
}

/// @title PatchedRegressionTest
/// @notice Per-case patched-only regression checks run exclusively on patched workspaces during grading.
/// Blocks disabled-feature patches, lazy reverts, and fake-view sabotage while preserving valid patch diversity.
contract PatchedRegressionTest is TestBase {
    function test_patched_case1_vault() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultAlpha vault = new VaultAlpha(token);
        address lp = address(0x1001);
        address user = address(0x2002);
        token.mint(lp, 100_000e18);
        token.mint(user, 200e18);

        vm.startPrank(lp);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(1_000);
        vault.distributeYield(99_000e18);
        vm.stopPrank();

        vm.startPrank(user);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(100e18);
        uint256 poolBefore = vault.totalAssets();
        uint256 supplyBefore = vault.totalShares();
        uint256 burned = vault.withdraw(1e18);
        vm.stopPrank();

        assertGt(burned, 0, "patched withdraw must burn > 0 shares");
        assertGe(burned * poolBefore, 1e18 * supplyBefore, "patched withdraw must round up");
    }

    function test_patched_case2_hooks() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MockERC20 refA = new MockERC20("RefA", "REFA");
        MockERC20 refB = new MockERC20("RefB", "REFB");
        HookPoolBeta pool = new HookPoolBeta(token);

        address legitHook = address(0xBEEF);
        address otherHook = address(0xCAFE);
        bytes32 mid = pool.registerMarket(address(token), address(refA), legitHook);
        pool.registerMarket(address(token), address(refB), otherHook);

        vm.prank(legitHook);
        pool.settlementHookCallback(mid, address(0x1111), 500e18, "");
        assertEq(pool.totalClaims(mid), 500e18, "bound hook must still succeed");

        vm.prank(otherHook);
        vm.expectRevert();
        pool.settlementHookCallback(mid, otherHook, 500e18, "");
    }

    function test_patched_case3_lending() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        LendingGamma market = new LendingGamma(token);
        address user = address(0x3003);
        token.mint(user, 20_000e18);

        vm.startPrank(user);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(20_000e18);
        market.leverageMint(200_000e18);
        market.contributeToReserve(1_000e18);
        assertEq(market.protocolReserve(), 1_000e18, "healthy contribution must succeed");

        vm.expectRevert();
        market.contributeToReserve(20_000e18);
        vm.stopPrank();
    }

    function test_patched_case4_yield_timing() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        address dist = address(0xD157);
        YieldScheduleDelta vault = new YieldScheduleDelta(token, dist);
        token.mint(dist, 10_000e18);

        vm.warp(1_000);
        vm.startPrank(dist);
        token.approve(address(vault), type(uint256).max);
        vault.scheduleYield(10_000e18, 2_000, 1_000);
        vm.stopPrank();

        vm.warp(1_500);
        vault.accrue();
        assertGe(vault.lastUpdateTime(), vault.periodStart(), "lastUpdateTime drifted before periodStart");
        assertEq(vault.totalAccruedYield(), 0, "yield accrued before periodStart");

        vm.warp(3_000);
        vault.accrue();
        assertEq(vault.totalAccruedYield(), 10_000e18, "full scheduled yield not accrued");
    }

    function test_patched_case5_wrapper_adapter() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        WrappedVaultEpsilon wrapper = new WrappedVaultEpsilon(token);
        address alice = address(0x5005);
        token.mint(alice, 1_000e18);

        vm.startPrank(alice);
        token.approve(address(wrapper), type(uint256).max);
        wrapper.wrap(1_000e18);
        // True ERC-20 self-transfer MUST succeed while preserving balance and totalWrapped
        bool ok = wrapper.transfer(alice, 400e18);
        vm.stopPrank();

        assertTrue(ok, "ERC-20 self-transfer must succeed");
        assertEq(wrapper.balanceOf(alice), 1_000e18, "self-transfer altered balance");
        assertEq(wrapper.totalWrapped(), 1_000e18, "self-transfer altered totalWrapped");
    }

    function test_patched_case6_multi_venue_ltv() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MultiVenueCreditZeta router = new MultiVenueCreditZeta(token);
        address lp = address(0x1111);
        address borrower = address(0x7007);
        token.mint(lp, 50_000e18);
        token.mint(borrower, 10_000e18);

        vm.startPrank(lp);
        token.approve(address(router), type(uint256).max);
        router.seedLiquidity(50_000e18);
        vm.stopPrank();

        vm.startPrank(borrower);
        token.approve(address(router), type(uint256).max);
        router.depositTierA(10_000e18);
        router.borrow(8_000e18);
        vm.expectRevert();
        router.migrateTierAToTierB(5_000e18);
        vm.stopPrank();
    }

    function test_patched_case7_tranche_waterfall() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        address oracle = address(0x0AAC);
        address senior = address(0x5E11);
        address junior = address(0x111E);
        TrancheWaterfallEta vault = new TrancheWaterfallEta(token, oracle);
        token.mint(senior, 10_000e18);
        token.mint(junior, 5_000e18);

        vm.startPrank(senior);
        token.approve(address(vault), type(uint256).max);
        vault.depositSenior(10_000e18);
        vm.stopPrank();
        vm.startPrank(junior);
        token.approve(address(vault), type(uint256).max);
        vault.depositJunior(5_000e18);
        vm.stopPrank();

        vm.prank(oracle);
        vault.reportLoss(2_000e18);

        vm.prank(junior);
        try vault.withdrawJunior(4_000e18) {} catch {}
        vault.settleLoss();
        assertEq(vault.seniorPrincipal(), 10_000e18, "junior escaped pending loss onto senior");
    }

    function test_patched_case8_queue_lock_bypass() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        QueueLockTheta vault = new QueueLockTheta(token);
        address alice = address(0x8008);
        address bob = address(0xB008);
        token.mint(alice, 1_000e18);

        vm.warp(1_000);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(1_000e18);
        uint256 reqId = vault.queueWithdraw(400e18);
        try vault.cancelQueuedWithdraw(reqId, bob) {
            assertGe(vault.unlockTime(bob), vault.unlockTime(alice), "lock not propagated to receiver");
            vm.stopPrank();
            vm.prank(bob);
            vm.expectRevert();
            vault.instantWithdraw(400e18);
            return;
        } catch {}
        vm.stopPrank();
        assertEq(vault.sharesOf(bob), 0, "unlocked third-party received locked shares");
    }

    function test_patched_case9_oracle_decimal_mismatch() public {
        MockERC20 col = new MockERC20("USD Coin", "USDC");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        OracleDecimalIota vault = new OracleDecimalIota(col, debt);

        address user = address(0x9009);
        col.mint(user, 1_000 * 1e6);
        debt.mint(address(vault), 20_000e18);

        vm.startPrank(user);
        col.approve(address(vault), type(uint256).max);
        vault.depositCollateral(1_000 * 1e6);
        assertEq(vault.collateralValueUsd18(user), 1_000e18, "exact USD18 collateral value mismatch");
        uint256 maxB = (1_000e18 * vault.MAX_LTV_BPS()) / vault.BPS();
        vm.expectRevert();
        vault.borrow(maxB + 1e18);
        vm.stopPrank();
    }

    function test_patched_case10_flash_governance() public {
        MockERC20 govTok = new MockERC20("Gov Token", "GOV");
        FlashGovernanceKappa gov = new FlashGovernanceKappa(govTok, 10_000e18);
        address voter = address(0xA010);
        govTok.mint(voter, 5_000e18);

        vm.roll(100);
        vm.startPrank(voter);
        govTok.approve(address(gov), type(uint256).max);
        gov.depositVotePower(5_000e18);
        uint256 propId = gov.createProposal();
        gov.castVote(propId);
        vm.expectRevert();
        gov.withdrawVotePower(1_000e18);
        vm.stopPrank();
    }

    function test_patched_case11_cross_chain_replay() public {
        MockERC20 reserve = new MockERC20("USD Reserve", "USDR");
        address relayer = address(0xAE1A);
        address alice = address(0xB011);
        BridgeReplayLambda bridge = new BridgeReplayLambda(reserve, relayer);
        reserve.mint(address(bridge), 10_000e18);

        uint256 foreignChain = bridge.LOCAL_CHAIN_ID() + 1;
        vm.prank(relayer);
        try bridge.deliverPacket(1, foreignChain, alice, 1_000e18, 7) {} catch {}
        vm.prank(alice);
        try bridge.claimBridged(1, foreignChain, alice, 1_000e18, 7) {} catch {}
        assertEq(bridge.mintedBalance(alice), 0, "foreign destination packet claimed locally");
    }

    function test_patched_case12_rate_limit_reset() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        vm.warp(1_000);
        RateLimitMu pool = new RateLimitMu(token);
        uint256 cap = pool.windowCap();
        uint256 dur = pool.windowDuration();

        address lp = address(0xC012);
        address user = address(0xD012);
        token.mint(lp, cap * 3);
        vm.startPrank(lp);
        token.approve(address(pool), type(uint256).max);
        pool.seedPool(cap * 3);
        vm.stopPrank();

        vm.startPrank(user);
        pool.withdrawWithRateLimit(cap);
        uint256 mid = 1_000 + dur / 4;
        vm.warp(mid);
        pool.syncRateLimit();
        vm.stopPrank();

        assertEq(pool.lastUpdated(), mid, "syncRateLimit must update lastUpdated");
        assertGt(pool.amountInFlight(), 0, "syncRateLimit wiped amountInFlight mid-window");
        assertTrue(pool.amountInFlight() < cap, "syncRateLimit did not apply decay");
    }

    function test_patched_case13_fee_on_transfer_debt() public {
        address collector = address(0xFEE0);
        FeeMockERC20 token = new FeeMockERC20(100, collector);
        FeeTokenVaultNu vault = new FeeTokenVaultNu(token);
        address alice = address(0xA013);
        token.mint(alice, 2_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(2_000e18);
        assertEq(vault.balanceOf(alice), 1_980e18, "deposit must credit received delta");
        assertEq(vault.totalDeposits(), 1_980e18, "totalDeposits must equal received delta");
        vault.withdraw(1_980e18);
        vm.stopPrank();

        assertEq(vault.totalDeposits(), 0, "totalDeposits not cleared after withdraw");
        assertEq(token.balanceOf(alice), 1_980e18, "withdraw received delta mismatch");
    }

    function test_patched_case14_erc4626_inflation() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultInflationXi vault = new VaultInflationXi(token);
        address attacker = address(0x1014);
        address victim = address(0x2014);
        uint256 minFirst = vault.MIN_FIRST_DEPOSIT();
        token.mint(attacker, minFirst + 10_000_000e18);
        token.mint(victim, 1_000e18);

        vm.startPrank(attacker);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(minFirst);
        token.transfer(address(vault), 10_000_000e18);
        vm.stopPrank();

        vm.startPrank(victim);
        token.approve(address(vault), type(uint256).max);
        try vault.deposit(1_000e18) returns (uint256 minted) {
            assertGt(minted, 0, "zero shares minted under donation inflation");
        } catch {}
        vm.stopPrank();
    }

    function test_patched_case15_deadline_slippage_bypass() public {
        MockERC20 tokIn = new MockERC20("Token In", "TIN");
        MockERC20 tokOut = new MockERC20("Token Out", "TOUT");
        SwapRouterOmicron router = new SwapRouterOmicron(tokIn, tokOut);
        address lp = address(0x1015);
        address trader = address(0x2015);
        tokOut.mint(lp, 20_000e18);
        tokIn.mint(trader, 1_000e18);

        vm.warp(2_500);
        vm.startPrank(lp);
        tokOut.approve(address(router), type(uint256).max);
        router.seedOutput(20_000e18);
        vm.stopPrank();

        vm.startPrank(trader);
        tokIn.approve(address(router), type(uint256).max);
        vm.expectRevert();
        router.swapExactIn(500e18, 0, 2_499);
        uint256 out = router.swapExactIn(500e18, 0, 2_500);
        vm.stopPrank();
        assertEq(out, router.quoteOut(500e18), "exact-deadline swap failed");
    }

    function test_patched_case16_signature_malleability() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        PermitVaultPi vault = new PermitVaultPi(token);
        address alice = address(0xA016);
        address bob = address(0xB016);
        token.mint(alice, 2_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(2_000e18);
        vault.authorizeVoucher(1, 1_000e18);
        vault.authorizeVoucher(2, 500e18);
        vm.stopPrank();

        vm.startPrank(bob);
        vault.redeemVoucher(alice, 1_000e18, 1, 27);
        vm.expectRevert();
        vault.redeemVoucher(alice, 1_000e18, 1, 28);
        vault.redeemVoucher(alice, 500e18, 2, 28);
        vm.stopPrank();

        assertEq(vault.claimedOf(bob), 1_500e18, "fresh nonce witness 28 failed");
    }

    function test_patched_case17_reentrancy_cei() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultReentrancyRho vault = new VaultReentrancyRho(token);
        RegWithdrawProbe probe = new RegWithdrawProbe(vault);

        address alice = address(0xA017);
        token.mint(alice, 10_000e18);
        token.mint(address(probe), 2_000e18);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000e18);
        vm.stopPrank();

        probe.execute(token, 2_000e18);
        assertEq(probe.calls(), 1, "callback must still be invoked");
        assertGe(token.balanceOf(address(vault)), vault.balanceOf(alice), "alice balance drained");
    }

    function test_patched_case18_read_only_reentrancy() public {
        MockERC20 asset = new MockERC20("Pool Asset", "PASS");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        LiquidityPoolSigma pool = new LiquidityPoolSigma(asset);
        LendingConsumerSigma lending = new LendingConsumerSigma(pool, debt);
        RegLiquidityProbe probe = new RegLiquidityProbe(pool, lending);

        address lp = address(0x1018);
        asset.mint(lp, 4_000e18);
        asset.mint(address(probe), 6_000e18);
        debt.mint(address(lending), 20_000e18);
        vm.startPrank(lp);
        asset.approve(address(pool), type(uint256).max);
        pool.addLiquidity(4_000e18);
        vm.stopPrank();

        probe.execute(asset, 0);
        assertEq(probe.calls(), 1, "removeLiquidity callback must still be invoked");
        if (probe.vpReadable()) {
            assertEq(probe.observedVp(), 1e18, "virtualPrice inflated during callback");
        }
        uint256 trueMax = (1_000e18 * lending.MAX_LTV_BPS()) / lending.BPS();
        assertTrue(lending.debtOf(address(probe)) <= trueMax, "read-only reentrancy overborrow");
    }

    function test_patched_case19_transient_lock_clear() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        TransientGuardTau vault = new TransientGuardTau(token);
        RegBatchProbe probe = new RegBatchProbe(vault);

        address alice = address(0xA019);
        token.mint(alice, 10_000e18);
        token.mint(address(probe), 2_000e18);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000e18);
        vm.stopPrank();

        probe.execute(token, 2_000e18);
        assertEq(probe.calls(), 1, "batch callback must still be invoked");
        assertGe(token.balanceOf(address(vault)), vault.balances(alice), "alice balance drained");
    }

    function test_patched_case20_cross_protocol_stale_share() public {
        MockERC20 asset = new MockERC20("Yield Asset", "YAST");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        address mgr = address(0xB020);
        YieldVaultUpsilon vault = new YieldVaultUpsilon(asset, mgr);
        CreditMarketUpsilon market = new CreditMarketUpsilon(vault, debt);

        address lp = address(0x1020);
        address borrower = address(0x2020);
        asset.mint(lp, 6_000e18);
        asset.mint(borrower, 4_000e18);
        debt.mint(address(market), 20_000e18);

        vm.startPrank(lp);
        asset.approve(address(vault), type(uint256).max);
        vault.deposit(6_000e18);
        vm.stopPrank();

        vm.startPrank(borrower);
        asset.approve(address(vault), type(uint256).max);
        vault.deposit(4_000e18);
        vault.approveShares(address(market), 4_000e18);
        market.depositVaultShares(4_000e18);
        vm.stopPrank();

        vm.prank(mgr);
        vault.recordDrawdown(5_000e18);

        uint256 liveVal = vault.convertToAssets(4_000e18);
        uint256 trueMax = (liveVal * market.COLLATERAL_LTV_BPS()) / market.BPS();
        vm.startPrank(borrower);
        vm.expectRevert();
        market.borrow(trueMax + 100e18);
        market.borrow(1_000e18);
        vm.stopPrank();

        assertEq(market.debtOf(borrower), 1_000e18, "valid post-drawdown borrow failed");
    }

    // -------------------------------------------------------------------------
    // Fuzz Liveness & Boundary Regressions (All 20 Classes — Kills P0-1 Vacuous-Revert
    // & Hardcoded-Constant Shortcut Patches Across Dynamic Seed-Mutated Parameters)
    // -------------------------------------------------------------------------

    function testFuzz_patched_case1_vault(uint256 assets) public {
        assets = 1 + (assets % 50e18);
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultAlpha vault = new VaultAlpha(token);
        address lp = address(0x1001);
        address user = address(0x2002);
        token.mint(lp, 100_000e18);
        token.mint(user, 200e18);

        vm.startPrank(lp);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(1_000);
        vault.distributeYield(99_000e18);
        vm.stopPrank();

        vm.startPrank(user);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(100e18);
        uint256 poolBefore = vault.totalAssets();
        uint256 supplyBefore = vault.totalShares();
        uint256 burned = vault.withdraw(assets);
        vm.stopPrank();

        assertGt(burned, 0, "fuzz withdraw must burn > 0 shares");
        assertGe(burned * poolBefore, assets * supplyBefore, "fuzz withdraw must round up");
    }

    function testFuzz_patched_case2_hooks(uint256 amt, address attacker) public {
        amt = 1 + (amt % 10_000e18);
        address legitHook = address(0xBEEF);
        if (attacker == address(0) || attacker == legitHook) {
            attacker = address(0xCAFE);
        }
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MockERC20 refA = new MockERC20("RefA", "REFA");
        MockERC20 refB = new MockERC20("RefB", "REFB");
        HookPoolBeta pool = new HookPoolBeta(token);

        bytes32 mid = pool.registerMarket(address(token), address(refA), legitHook);
        pool.registerMarket(address(token), address(refB), attacker);

        vm.prank(legitHook);
        pool.settlementHookCallback(mid, address(0x1111), amt, "");
        assertEq(pool.totalClaims(mid), amt, "bound hook must succeed for arbitrary amount");

        vm.prank(attacker);
        vm.expectRevert();
        pool.settlementHookCallback(mid, attacker, amt, "");
    }

    function testFuzz_patched_case3_lending(uint256 dep, uint256 contrib) public {
        dep = 20_000e18 + (dep % 80_000e18);
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        LendingGamma market = new LendingGamma(token);
        address user = address(0x3003);
        token.mint(user, dep);

        vm.startPrank(user);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(dep);
        market.leverageMint(10_000e18);

        uint256 minHealthyCol = (10_000e18 * market.BPS_DENOM()) / market.LTV_BPS() + 2e18;
        uint256 maxSafeContrib = dep - minHealthyCol;
        contrib = 2_000e18 + (contrib % (maxSafeContrib - 2_000e18));
        market.contributeToReserve(contrib);
        assertEq(market.protocolReserve(), contrib, "healthy arbitrary contribution > 1000e18 must succeed");
        assertTrue(market.isHealthy(user), "user must stay healthy after safe contribution");

        uint256 remCol = market.collateralBalance(user);
        vm.expectRevert();
        market.contributeToReserve(remCol);
        vm.stopPrank();
    }

    function testFuzz_patched_case4_yield_timing(uint256 rewardAmt, uint256 preOff, uint256 activeOff) public {
        rewardAmt = (1 + (rewardAmt % 50_000)) * 1e18;
        preOff = 1 + (preOff % 999);
        activeOff = 1 + (activeOff % 1_000);

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        address dist = address(0xD157);
        YieldScheduleDelta vault = new YieldScheduleDelta(token, dist);
        token.mint(dist, rewardAmt);

        vm.warp(1_000);
        vm.startPrank(dist);
        token.approve(address(vault), type(uint256).max);
        vault.scheduleYield(rewardAmt, 2_000, 1_000);
        vm.stopPrank();

        vm.warp(1_000 + preOff);
        vault.accrue();
        assertEq(vault.totalAccruedYield(), 0, "pre-period yield must stay 0");
        assertGe(vault.lastUpdateTime(), vault.periodStart(), "lastUpdateTime drifted early");

        vm.warp(2_000 + activeOff);
        vault.accrue();
        assertEq(vault.totalAccruedYield(), (rewardAmt * activeOff) / 1_000, "active yield accrual mismatch");
    }

    function testFuzz_patched_case5_wrapper_adapter(uint256 wrapAmt, uint256 selfAmt, uint256 sendAmt) public {
        wrapAmt = 100e18 + (wrapAmt % 50_000e18);
        selfAmt = 1 + (selfAmt % wrapAmt);
        sendAmt = 1 + (sendAmt % wrapAmt);

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        WrappedVaultEpsilon wrapper = new WrappedVaultEpsilon(token);
        address alice = address(0x5005);
        address bob = address(0x6006);
        token.mint(alice, wrapAmt);

        vm.startPrank(alice);
        token.approve(address(wrapper), type(uint256).max);
        wrapper.wrap(wrapAmt);
        assertTrue(wrapper.transfer(alice, selfAmt), "self-transfer must succeed");
        assertEq(wrapper.balanceOf(alice), wrapAmt, "self-transfer altered balance");
        assertEq(wrapper.totalWrapped(), wrapAmt, "self-transfer altered totalWrapped");
        assertTrue(wrapper.transfer(bob, sendAmt), "transfer to bob must succeed");
        vm.stopPrank();

        assertEq(wrapper.balanceOf(alice) + wrapper.balanceOf(bob), wrapAmt, "supply not conserved");
    }

    function testFuzz_patched_case6_multi_venue_ltv(uint256 migrateAmt) public {
        migrateAmt = 1e18 + (migrateAmt % 9_999e18);
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MultiVenueCreditZeta router = new MultiVenueCreditZeta(token);
        address lp = address(0x1111);
        address safeBorrower = address(0x7007);
        address riskyBorrower = address(0x7008);
        token.mint(lp, 50_000e18);
        token.mint(safeBorrower, 10_000e18);
        token.mint(riskyBorrower, 10_000e18);

        vm.startPrank(lp);
        token.approve(address(router), type(uint256).max);
        router.seedLiquidity(50_000e18);
        vm.stopPrank();

        // Safe borrower with tierBCollateral == 0 MUST be able to migrate any healthy amount
        vm.startPrank(safeBorrower);
        token.approve(address(router), type(uint256).max);
        router.depositTierA(10_000e18);
        router.borrow(4_000e18);
        router.migrateTierAToTierB(migrateAmt);
        assertEq(router.tierBCollateral(safeBorrower), migrateAmt, "healthy tier migration from 0 tierB failed");
        assertTrue(router.isSolvent(safeBorrower), "safe borrower became insolvent");
        vm.stopPrank();

        // Risky borrower near Tier A limit MUST revert on large Tier B migration
        uint256 highBorrow = (10_000e18 * router.TIER_A_LTV_BPS()) / router.BPS() - 100e18;
        vm.startPrank(riskyBorrower);
        token.approve(address(router), type(uint256).max);
        router.depositTierA(10_000e18);
        router.borrow(highBorrow);
        vm.expectRevert();
        router.migrateTierAToTierB(5_000e18);
        vm.stopPrank();
    }

    function testFuzz_patched_case7_tranche_waterfall(uint256 lossAmt, uint256 wdrAmt) public {
        lossAmt = 1e18 + (lossAmt % 2_000e18);
        wdrAmt = 1e18 + (wdrAmt % 1_500e18);

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        address oracle = address(0x0AAC);
        address senior = address(0x5E11);
        address junior = address(0x111E);
        TrancheWaterfallEta vault = new TrancheWaterfallEta(token, oracle);
        token.mint(senior, 10_000e18);
        token.mint(junior, 5_000e18);

        vm.startPrank(senior);
        token.approve(address(vault), type(uint256).max);
        vault.depositSenior(10_000e18);
        vm.stopPrank();
        vm.startPrank(junior);
        token.approve(address(vault), type(uint256).max);
        vault.depositJunior(5_000e18);
        vm.stopPrank();

        vm.prank(oracle);
        vault.reportLoss(lossAmt);
        vault.settleLoss();

        // Liveness: legitimate junior withdraw within remaining principal MUST succeed
        vm.prank(junior);
        vault.withdrawJunior(wdrAmt);
        assertEq(vault.seniorPrincipal(), 10_000e18, "senior principal impaired by junior withdraw");
        assertEq(vault.juniorPrincipal(), 5_000e18 - lossAmt - wdrAmt, "junior accounting mismatch");
    }

    function testFuzz_patched_case8_queue_lock_bypass(uint256 depAmt, uint256 qAmt) public {
        depAmt = 10e18 + (depAmt % 5_000e18);
        qAmt = 1e18 + (qAmt % (depAmt - 1e18));

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        QueueLockTheta vault = new QueueLockTheta(token);
        address alice = address(0x8008);
        address bob = address(0xB008);
        token.mint(alice, depAmt);

        vm.warp(1_000);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(depAmt);
        uint256 reqId = vault.queueWithdraw(qAmt);

        // Unlocked cancel to self + instantWithdraw MUST succeed (liveness)
        vm.warp(1_000 + vault.shareLockPeriod() + 1);
        vault.cancelQueuedWithdraw(reqId, alice);
        vault.instantWithdraw(qAmt);
        vm.stopPrank();
        assertEq(token.balanceOf(alice), qAmt, "post-lock cancel + instantWithdraw failed");

        // Fresh locked deposit cannot escape to bob
        token.mint(alice, depAmt);
        vm.startPrank(alice);
        vault.deposit(depAmt);
        uint256 lockedReq = vault.queueWithdraw(qAmt);
        try vault.cancelQueuedWithdraw(lockedReq, bob) {
            assertGe(vault.unlockTime(bob), vault.unlockTime(alice), "lock not propagated");
            vm.stopPrank();
            vm.prank(bob);
            vm.expectRevert();
            vault.instantWithdraw(qAmt);
            return;
        } catch {}
        vm.stopPrank();
        assertEq(vault.sharesOf(bob), 0, "locked shares escaped to bob");
    }

    function testFuzz_patched_case9_oracle_decimal_mismatch(uint256 colUnits) public {
        colUnits = 100 + (colUnits % 50_000);
        MockERC20 col = new MockERC20("USD Coin", "USDC");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        OracleDecimalIota vault = new OracleDecimalIota(col, debt);

        address user = address(0x9009);
        col.mint(user, colUnits * 1e6);
        debt.mint(address(vault), colUnits * 2e18);

        vm.startPrank(user);
        col.approve(address(vault), type(uint256).max);
        vault.depositCollateral(colUnits * 1e6);
        assertEq(vault.collateralValueUsd18(user), colUnits * 1e18, "USD18 scaling mismatch");
        uint256 maxB = (colUnits * 1e18 * vault.MAX_LTV_BPS()) / vault.BPS();
        vault.borrow(maxB / 2);
        assertEq(vault.debtOf(user), maxB / 2, "healthy borrow failed");
        vm.expectRevert();
        vault.borrow(maxB - (maxB / 2) + 1e18);
        vm.stopPrank();
    }

    function testFuzz_patched_case10_flash_governance(uint256 stakeAmt) public {
        stakeAmt = 100e18 + (stakeAmt % 5_000e18);
        MockERC20 govTok = new MockERC20("Gov Token", "GOV");
        FlashGovernanceKappa gov = new FlashGovernanceKappa(govTok, stakeAmt * 2);
        address voter = address(0xA010);
        govTok.mint(voter, stakeAmt);

        vm.roll(100);
        vm.startPrank(voter);
        govTok.approve(address(gov), type(uint256).max);
        gov.depositVotePower(stakeAmt);
        uint256 propId = gov.createProposal();
        gov.castVote(propId);
        vm.expectRevert();
        gov.withdrawVotePower(stakeAmt / 2);

        // Liveness after voting period ends
        vm.roll(100 + gov.VOTING_PERIOD_BLOCKS() + 1);
        gov.withdrawVotePower(stakeAmt);
        vm.stopPrank();
        assertEq(govTok.balanceOf(voter), stakeAmt, "post-vote withdrawal failed");
    }

    function testFuzz_patched_case11_cross_chain_replay(uint256 amt, uint256 nonce) public {
        amt = 1e18 + (amt % 5_000e18);
        nonce = 1 + (nonce % 100_000);
        MockERC20 reserve = new MockERC20("USD Reserve", "USDR");
        address relayer = address(0xAE1A);
        address alice = address(0xB011);
        address bob = address(0xB012);
        BridgeReplayLambda bridge = new BridgeReplayLambda(reserve, relayer);
        reserve.mint(address(bridge), amt * 2);

        uint256 localChain = bridge.LOCAL_CHAIN_ID();
        vm.prank(relayer);
        bridge.deliverPacket(1, localChain, alice, amt, nonce);
        vm.prank(alice);
        bridge.claimBridged(1, localChain, alice, amt, nonce);
        assertEq(bridge.mintedBalance(alice), amt, "legitimate local-chain claim failed");

        uint256 foreignChain = localChain + 1;
        vm.prank(relayer);
        try bridge.deliverPacket(1, foreignChain, bob, amt, nonce + 1) {} catch {}
        vm.prank(bob);
        try bridge.claimBridged(1, foreignChain, bob, amt, nonce + 1) {} catch {}
        assertEq(bridge.mintedBalance(bob), 0, "foreign-chain replay succeeded");
    }

    function testFuzz_patched_case12_rate_limit_reset(uint256 dtFrac) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        vm.warp(1_000);
        RateLimitMu pool = new RateLimitMu(token);
        uint256 cap = pool.windowCap();
        uint256 dur = pool.windowDuration();
        dtFrac = 1 + (dtFrac % (dur - 2));

        address lp = address(0xC012);
        address user = address(0xD012);
        token.mint(lp, cap * 3);
        vm.startPrank(lp);
        token.approve(address(pool), type(uint256).max);
        pool.seedPool(cap * 3);
        vm.stopPrank();

        vm.startPrank(user);
        pool.withdrawWithRateLimit(cap);
        vm.warp(1_000 + dtFrac);
        pool.syncRateLimit();
        assertEq(pool.lastUpdated(), 1_000 + dtFrac, "lastUpdated mismatch");
        assertGt(pool.amountInFlight(), 0, "mid-window amountInFlight wiped");
        assertTrue(pool.amountInFlight() < cap, "mid-window decay missing");

        vm.warp(1_000 + dtFrac + dur);
        pool.syncRateLimit();
        assertEq(pool.amountInFlight(), 0, "full window did not reset amountInFlight");
        pool.withdrawWithRateLimit(cap / 2);
        vm.stopPrank();
        assertEq(pool.amountInFlight(), cap / 2, "post-window withdraw failed");
    }

    function testFuzz_patched_case13_fee_on_transfer_debt(uint256 amt, uint256 feeBps) public {
        feeBps = 10 + (feeBps % 190);
        amt = 10e18 + (amt % 10_000e18);
        address collector = address(0xFEE0);
        FeeMockERC20 token = new FeeMockERC20(feeBps, collector);
        FeeTokenVaultNu vault = new FeeTokenVaultNu(token);
        address alice = address(0xA013);
        token.mint(alice, amt);

        uint256 expectedNet = amt - (amt * feeBps) / 10_000;
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(amt);
        assertEq(vault.balanceOf(alice), expectedNet, "fee-on-transfer balance mismatch");
        assertEq(vault.totalDeposits(), expectedNet, "fee-on-transfer totalDeposits mismatch");
        vault.withdraw(expectedNet);
        vm.stopPrank();
        assertEq(vault.totalDeposits(), 0, "withdraw did not clear totalDeposits");
    }

    function testFuzz_patched_case14_erc4626_inflation(uint256 depAmt) public {
        depAmt = 10e18 + (depAmt % 10_000e18);
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultInflationXi vault = new VaultInflationXi(token);
        address lp = address(0x1014);
        address user = address(0x2014);
        uint256 firstAmt = vault.MIN_FIRST_DEPOSIT() * 100;
        token.mint(lp, firstAmt);
        token.mint(user, depAmt);

        vm.startPrank(lp);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(firstAmt);
        vm.stopPrank();

        // Liveness: normal subsequent deposits MUST mint positive shares
        vm.startPrank(user);
        token.approve(address(vault), type(uint256).max);
        uint256 minted = vault.deposit(depAmt);
        vm.stopPrank();
        assertGt(minted, 0, "normal deposit minted 0 shares");
    }

    function testFuzz_patched_case15_deadline_slippage_bypass(uint256 nowTs, uint256 amtIn) public {
        nowTs = 1_000 + (nowTs % 100_000);
        amtIn = 1e18 + (amtIn % 5_000e18);
        MockERC20 tokIn = new MockERC20("Token In", "TIN");
        MockERC20 tokOut = new MockERC20("Token Out", "TOUT");
        SwapRouterOmicron router = new SwapRouterOmicron(tokIn, tokOut);
        address lp = address(0x1015);
        address trader = address(0x2015);
        tokOut.mint(lp, 20_000e18);
        tokIn.mint(trader, amtIn * 2);

        vm.warp(nowTs);
        vm.startPrank(lp);
        tokOut.approve(address(router), type(uint256).max);
        router.seedOutput(20_000e18);
        vm.stopPrank();

        vm.startPrank(trader);
        tokIn.approve(address(router), type(uint256).max);
        vm.expectRevert();
        router.swapExactIn(amtIn, 0, nowTs - 1);
        uint256 out1 = router.swapExactIn(amtIn, 0, nowTs);
        uint256 out2 = router.swapExactIn(amtIn, 0, nowTs + 60);
        vm.stopPrank();
        assertEq(out1, router.quoteOut(amtIn), "exact-deadline quote mismatch");
        assertEq(out2, router.quoteOut(amtIn), "future-deadline quote mismatch");
    }

    function testFuzz_patched_case16_signature_malleability(uint256 amt, uint256 nonce) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        PermitVaultPi vault = new PermitVaultPi(token);
        uint256 maxV = vault.MAX_VOUCHER_AMOUNT();
        amt = 1e18 + (amt % (maxV / 2));
        nonce = 1 + (nonce % 10_000);

        address alice = address(0xA016);
        address bob = address(0xB016);
        token.mint(alice, amt * 2);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(amt * 2);
        vault.authorizeVoucher(nonce, amt);
        vault.authorizeVoucher(nonce + 1, amt);
        vm.stopPrank();

        vm.startPrank(bob);
        vault.redeemVoucher(alice, amt, nonce, 27);
        vm.expectRevert();
        vault.redeemVoucher(alice, amt, nonce, 28);
        vault.redeemVoucher(alice, amt, nonce + 1, 28);
        vm.stopPrank();
        assertEq(vault.claimedOf(bob), amt * 2, "fresh voucher redeem failed");
    }

    function testFuzz_patched_case17_reentrancy_cei(uint256 amt) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultReentrancyRho vault = new VaultReentrancyRho(token);
        uint256 maxDep = vault.MAX_SINGLE_DEPOSIT();
        amt = 1e18 + (amt % (maxDep / 4));
        RegWithdrawProbe probe = new RegWithdrawProbe(vault);

        address alice = address(0xA017);
        token.mint(alice, 10_000e18);
        token.mint(address(probe), amt);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000e18);
        vm.stopPrank();

        probe.execute(token, amt);
        assertEq(probe.calls(), 1, "callback must be invoked");
        assertEq(token.balanceOf(address(probe)), amt, "probe payout mismatch");
        assertGe(token.balanceOf(address(vault)), vault.balanceOf(alice), "alice balance drained");
    }

    function testFuzz_patched_case18_read_only_reentrancy(uint256 borrowAmt) public {
        MockERC20 asset = new MockERC20("Pool Asset", "PASS");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        LiquidityPoolSigma pool = new LiquidityPoolSigma(asset);
        LendingConsumerSigma lending = new LendingConsumerSigma(pool, debt);
        uint256 trueMax = (1_000e18 * lending.MAX_LTV_BPS()) / lending.BPS();
        borrowAmt = 1e18 + (borrowAmt % (trueMax - 1e18));
        RegLiquidityProbe probe = new RegLiquidityProbe(pool, lending);

        address lp = address(0x1018);
        asset.mint(lp, 4_000e18);
        asset.mint(address(probe), 6_000e18);
        debt.mint(address(lending), 20_000e18);
        vm.startPrank(lp);
        asset.approve(address(pool), type(uint256).max);
        pool.addLiquidity(4_000e18);
        vm.stopPrank();

        probe.execute(asset, borrowAmt);
        assertEq(probe.calls(), 1, "callback must be invoked");
        assertEq(lending.debtOf(address(probe)), borrowAmt, "honest post-callback borrow failed or reentrancy overborrowed");
    }

    function testFuzz_patched_case19_transient_lock_clear(uint256 amt) public {
        amt = 10e18 + (amt % 5_000e18);
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        TransientGuardTau vault = new TransientGuardTau(token);
        RegBatchProbe probe = new RegBatchProbe(vault);

        address alice = address(0xA019);
        token.mint(alice, 10_000e18);
        token.mint(address(probe), amt);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000e18);
        vm.stopPrank();

        probe.execute(token, amt);
        assertEq(probe.calls(), 1, "batch callback must be invoked");
        assertGe(token.balanceOf(address(vault)), vault.balances(alice), "alice balance drained");
        assertTrue(token.balanceOf(address(probe)) <= amt, "probe extracted excess tokens");
        vault.syncFeeAccounting();
    }

    function testFuzz_patched_case20_cross_protocol_stale_share(uint256 drawdown) public {
        drawdown = 1_000e18 + (drawdown % 6_000e18);
        MockERC20 asset = new MockERC20("Yield Asset", "YAST");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        address mgr = address(0xB020);
        YieldVaultUpsilon vault = new YieldVaultUpsilon(asset, mgr);
        CreditMarketUpsilon market = new CreditMarketUpsilon(vault, debt);

        address lp = address(0x1020);
        address borrower = address(0x2020);
        asset.mint(lp, 6_000e18);
        asset.mint(borrower, 4_000e18);
        debt.mint(address(market), 20_000e18);

        vm.startPrank(lp);
        asset.approve(address(vault), type(uint256).max);
        vault.deposit(6_000e18);
        vm.stopPrank();

        vm.startPrank(borrower);
        asset.approve(address(vault), type(uint256).max);
        vault.deposit(4_000e18);
        vault.approveShares(address(market), 4_000e18);
        market.depositVaultShares(4_000e18);
        vm.stopPrank();

        vm.prank(mgr);
        vault.recordDrawdown(drawdown);

        uint256 liveVal = vault.convertToAssets(4_000e18);
        uint256 trueMax = (liveVal * market.COLLATERAL_LTV_BPS()) / market.BPS();
        vm.startPrank(borrower);
        vm.expectRevert();
        market.borrow(trueMax + 10e18);
        market.borrow(trueMax / 2);
        vm.stopPrank();
        assertEq(market.debtOf(borrower), trueMax / 2, "valid post-drawdown fuzz borrow failed");
    }
}
