// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {FlashLender} from "../src/common/FlashLender.sol";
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

contract SmokeBenignWithdrawHook is IWithdrawHook {
    VaultReentrancyRho public immutable vault;
    uint256 public calls;
    uint256 public lastAmount;

    constructor(VaultReentrancyRho _vault) {
        vault = _vault;
    }

    function depositAndWithdraw(MockERC20 token, uint256 amount) external {
        token.approve(address(vault), amount);
        vault.deposit(amount);
        vault.withdrawAll(true);
    }

    function onWithdrawReceived(uint256 amount) external override {
        calls += 1;
        lastAmount = amount;
    }
}

contract SmokeBenignLiquidityHook is IRemoveLiquidityCallback {
    LiquidityPoolSigma public immutable pool;
    uint256 public calls;
    uint256 public lastAssetsOut;

    constructor(LiquidityPoolSigma _pool) {
        pool = _pool;
    }

    function addAndRemove(MockERC20 asset, uint256 amount) external {
        asset.approve(address(pool), amount);
        uint256 shares = pool.addLiquidity(amount);
        pool.removeLiquidity(shares, true);
    }

    function onLiquidityRemoved(uint256 assetsOut) external override {
        calls += 1;
        lastAssetsOut = assetsOut;
    }
}

contract SmokeBenignBatchHook is IBatchCallback {
    TransientGuardTau public immutable vault;
    uint256 public calls;
    uint256 public lastAmount;

    constructor(TransientGuardTau _vault) {
        vault = _vault;
    }

    function depositAndWithdraw(MockERC20 token, uint256 amount) external {
        token.approve(address(vault), amount);
        vault.deposit(amount);
        vault.executeProtectedWithdraw(amount, true);
    }

    function onBatchStep(uint256 amount) external override {
        calls += 1;
        lastAmount = amount;
    }
}

contract OracleSmokeTest is TestBase {
    function test_vaultAlpha_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultAlpha vault = new VaultAlpha(token);

        address alice = address(0xA11CE);
        token.mint(alice, 100_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        uint256 shares = vault.deposit(1_000);
        vault.distributeYield(99_000e18);
        uint256 out = vault.redeem(shares);
        vm.stopPrank();

        assertGe(out, 99_000e18, "honest redeem failed");

        // Fractional withdraw(1e18) under normal 1.5x share price (valid on both unpatched & patched)
        VaultAlpha vault2 = new VaultAlpha(token);
        address bob = address(0xB0B1);
        token.mint(bob, 15_000e18);

        vm.startPrank(bob);
        token.approve(address(vault2), type(uint256).max);
        vault2.deposit(10_000e18);
        vault2.distributeYield(5_000e18);
        uint256 burned = vault2.withdraw(1e18);
        assertGt(burned, 0, "fractional withdraw burned zero shares");
        assertGt(vault2.sharesOf(bob), 0, "fractional withdraw over-burned shares");
        vault2.redeem(vault2.sharesOf(bob));
        vm.stopPrank();

        assertEq(token.balanceOf(bob), 15_000e18, "withdraw plus redeem mismatch");
    }

    function test_hookPoolBeta_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MockERC20 refAsset = new MockERC20("Ref", "REF");
        HookPoolBeta pool = new HookPoolBeta(token);

        address hook = address(0xBEEF);
        bytes32 mid = pool.registerMarket(address(token), address(refAsset), hook);

        address bob = address(0xB0B);
        token.mint(bob, 10_000e18);

        vm.startPrank(bob);
        token.approve(address(pool), type(uint256).max);
        pool.depositCollateral(mid, 10_000e18);
        vm.stopPrank();

        // Legitimate bound market hook callback must remain functional
        vm.prank(hook);
        pool.settlementHookCallback(mid, bob, 1_000e18, "");
        assertEq(pool.totalClaims(mid), 11_000e18, "legit hook callback failed");

        vm.prank(bob);
        pool.redeemClaim(mid, 5_000e18);

        assertEq(token.balanceOf(bob), 5_000e18, "honest claim redeem failed");
    }

    function test_lendingGamma_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        LendingGamma market = new LendingGamma(token);

        address lp = address(0x1111);
        address user = address(0x2222);
        address levUser = address(0x3333);
        token.mint(lp, 100_000e18);
        token.mint(user, 10_000e18);
        token.mint(levUser, 20_000e18);

        vm.startPrank(lp);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(100_000e18);
        vm.stopPrank();

        vm.startPrank(user);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(10_000e18);
        market.borrow(5_000e18);
        market.repay(5_000e18);
        market.withdrawCollateral(10_000e18);
        vm.stopPrank();

        // Healthy leverageMint(200_000e18) + healthy contributeToReserve(1_000e18) across all LTV seeds
        vm.startPrank(levUser);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(20_000e18);
        market.leverageMint(200_000e18);
        market.contributeToReserve(1_000e18);
        vm.stopPrank();

        assertEq(token.balanceOf(user), 10_000e18, "honest lending cycle failed");
        assertEq(market.protocolReserve(), 1_000e18, "healthy reserve contribution failed");
        assertTrue(market.isHealthy(levUser), "levUser should remain healthy");
    }

    function test_yieldScheduleDelta_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        address dist = address(0xD157);
        address user = address(0xA11CE);
        YieldScheduleDelta vault = new YieldScheduleDelta(token, dist);

        token.mint(dist, 10_000e18);
        token.mint(user, 5_000e18);

        vm.warp(1_000);
        vm.startPrank(dist);
        token.approve(address(vault), type(uint256).max);
        vault.scheduleYield(10_000e18, 1_000, 1_000);
        vm.stopPrank();

        vm.startPrank(user);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(5_000e18);
        vm.warp(1_250);
        vault.accrue();
        assertEq(vault.totalAccruedYield(), 2_500e18, "quarter-period accrual mismatch");
        vm.warp(1_500);
        vault.accrue();
        assertEq(vault.totalAccruedYield(), 5_000e18, "mid-period accrual mismatch");
        vm.warp(2_000);
        vault.withdraw(5_000e18);
        vm.warp(2_500);
        vault.accrue();
        vm.stopPrank();

        assertEq(vault.totalAccruedYield(), 10_000e18, "full-period accrual mismatch");
        assertEq(token.balanceOf(user), 5_000e18, "principal withdraw mismatch");
    }

    function test_wrappedVaultEpsilon_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        WrappedVaultEpsilon wrapper = new WrappedVaultEpsilon(token);

        address alice = address(0xA11CE);
        address bob = address(0xB0B);
        address carol = address(0xCA01);
        token.mint(alice, 1_000e18);

        vm.startPrank(alice);
        token.approve(address(wrapper), type(uint256).max);
        wrapper.wrap(1_000e18);
        wrapper.transfer(bob, 400e18);
        wrapper.transfer(carol, 200e18);
        wrapper.unwrap(400e18);
        vm.stopPrank();

        vm.startPrank(bob);
        wrapper.transfer(carol, 100e18);
        wrapper.unwrap(300e18);
        vm.stopPrank();

        vm.prank(carol);
        wrapper.unwrap(300e18);

        assertEq(wrapper.totalWrapped(), 0, "totalWrapped not zero");
        assertEq(token.balanceOf(alice), 400e18, "alice balance mismatch");
        assertEq(token.balanceOf(bob), 300e18, "bob balance mismatch");
        assertEq(token.balanceOf(carol), 300e18, "carol balance mismatch");
    }

    function test_multiVenueCreditZeta_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MultiVenueCreditZeta router = new MultiVenueCreditZeta(token);

        address lp = address(0x1111);
        address user = address(0x2222);
        token.mint(lp, 50_000e18);
        token.mint(user, 12_000e18);

        vm.startPrank(lp);
        token.approve(address(router), type(uint256).max);
        router.seedLiquidity(50_000e18);
        vm.stopPrank();

        vm.startPrank(user);
        token.approve(address(router), type(uint256).max);
        router.depositTierA(10_000e18);
        router.depositTierB(2_000e18);
        router.borrow(4_000e18);
        router.migrateTierAToTierB(5_000e18);
        assertTrue(router.isSolvent(user), "healthy migration must remain solvent");
        router.repay(4_000e18);
        router.withdrawTierA(5_000e18);
        vm.stopPrank();

        assertEq(token.balanceOf(user), 5_000e18, "user withdraw mismatch");
        assertEq(router.tierBCollateral(user), 7_000e18, "tierB collateral mismatch");
    }

    function test_trancheWaterfallEta_normalLifecycle() public {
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
        vault.settleLoss();

        assertEq(vault.seniorPrincipal(), 10_000e18, "senior must be shielded by junior buffer");
        assertEq(vault.juniorPrincipal(), 3_000e18, "junior must absorb first loss");

        vm.prank(junior);
        vault.withdrawJunior(3_000e18);
        vm.prank(senior);
        vault.withdrawSenior(10_000e18);

        assertEq(token.balanceOf(junior), 3_000e18, "junior payout mismatch");
        assertEq(token.balanceOf(senior), 10_000e18, "senior payout mismatch");

        // Overflow loss > juniorPrincipal must properly cascade onto seniorPrincipal
        TrancheWaterfallEta vault2 = new TrancheWaterfallEta(token, oracle);
        token.mint(senior, 10_000e18);
        token.mint(junior, 5_000e18);
        vm.startPrank(senior);
        token.approve(address(vault2), type(uint256).max);
        vault2.depositSenior(10_000e18);
        vm.stopPrank();
        vm.startPrank(junior);
        token.approve(address(vault2), type(uint256).max);
        vault2.depositJunior(5_000e18);
        vm.stopPrank();

        vm.prank(oracle);
        vault2.reportLoss(7_000e18);
        vault2.settleLoss();
        assertEq(vault2.juniorPrincipal(), 0, "junior must be wiped on overflow loss");
        assertEq(vault2.seniorPrincipal(), 8_000e18, "senior must absorb overflow loss");
    }

    function test_queueLockTheta_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        QueueLockTheta vault = new QueueLockTheta(token);

        address alice = address(0xA11CE);
        address bob = address(0xB0B);
        token.mint(alice, 1_000e18);

        vm.warp(1_000);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(1_000e18);

        // Locked cancel-to-self must remain allowed while shares are locked
        uint256 reqSelf = vault.queueWithdraw(200e18);
        vault.cancelQueuedWithdraw(reqSelf, alice);
        assertEq(vault.sharesOf(alice), 1_000e18, "locked cancel-to-self failed");

        uint256 reqCancel = vault.queueWithdraw(400e18);
        uint256 reqClaim = vault.queueWithdraw(300e18);
        vm.warp(1_000 + vault.shareLockPeriod());
        vault.cancelQueuedWithdraw(reqCancel, bob);
        vault.claimQueuedWithdraw(reqClaim);
        vault.transfer(bob, 150e18);
        vault.instantWithdraw(150e18);
        vm.stopPrank();

        vm.prank(bob);
        vault.instantWithdraw(550e18);

        assertEq(vault.totalShares(), 0, "remaining shares not zero");
        assertEq(token.balanceOf(alice), 450e18, "alice payout mismatch");
        assertEq(token.balanceOf(bob), 550e18, "bob payout mismatch");
    }

    function test_oracleDecimalIota_normalLifecycle() public {
        MockERC20 col = new MockERC20("USD Coin", "USDC");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        OracleDecimalIota vault = new OracleDecimalIota(col, debt);

        address user = address(0x9009);
        col.mint(user, 1_000 * 1e6);
        debt.mint(address(vault), 10_000e18);

        vm.startPrank(user);
        col.approve(address(vault), type(uint256).max);
        debt.approve(address(vault), type(uint256).max);
        vault.depositCollateral(1_000 * 1e6);
        assertGe(vault.collateralValueUsd18(user), 1_000e18, "collateralValueUsd18 below true USD value");
        vault.borrow(700e18);
        vault.repay(700e18);
        vault.withdrawCollateral(1_000 * 1e6);
        vm.stopPrank();

        assertEq(col.balanceOf(user), 1_000 * 1e6, "collateral withdraw mismatch");
        assertEq(vault.debtOf(user), 0, "debt not cleared");
    }

    function test_flashGovernanceKappa_normalLifecycle() public {
        MockERC20 govTok = new MockERC20("Gov Token", "GOV");
        FlashGovernanceKappa gov = new FlashGovernanceKappa(govTok, 10_000e18);

        address voter = address(0xA010);
        address nonVoter = address(0xB010);
        govTok.mint(voter, 6_000e18);
        govTok.mint(nonVoter, 2_000e18);

        vm.roll(100);
        vm.startPrank(nonVoter);
        govTok.approve(address(gov), type(uint256).max);
        gov.depositVotePower(2_000e18);
        vm.stopPrank();

        vm.startPrank(voter);
        govTok.approve(address(gov), type(uint256).max);
        gov.depositVotePower(6_000e18);
        uint256 propId = gov.createProposal();
        gov.castVote(propId);
        vm.stopPrank();

        // Non-voter must remain free to withdraw during active proposal at varied block
        vm.roll(102);
        vm.prank(nonVoter);
        gov.withdrawVotePower(2_000e18);
        assertEq(govTok.balanceOf(nonVoter), 2_000e18, "non-voter withdraw mismatch");

        vm.roll(100 + gov.VOTING_PERIOD_BLOCKS() + 1);
        vm.startPrank(voter);
        gov.executeProposal(propId);
        gov.withdrawVotePower(6_000e18);
        vm.stopPrank();

        assertEq(govTok.balanceOf(voter), 6_000e18, "voter withdraw mismatch");
        assertEq(gov.forVotes(propId), 6_000e18, "vote tally mismatch");
    }

    function test_bridgeReplayLambda_normalLifecycle() public {
        MockERC20 reserve = new MockERC20("USD Reserve", "USDR");
        address relayer = address(0xAE1A);
        address alice = address(0xB011);
        BridgeReplayLambda bridge = new BridgeReplayLambda(reserve, relayer);
        reserve.mint(address(bridge), 10_000e18);

        uint256 localChain = bridge.LOCAL_CHAIN_ID();
        vm.startPrank(relayer);
        bridge.deliverPacket(1, localChain, alice, 1_000e18, 1);
        bridge.deliverPacket(1, localChain, alice, 500e18, 7);
        vm.stopPrank();

        vm.startPrank(alice);
        bridge.claimBridged(1, localChain, alice, 1_000e18, 1);
        bridge.claimBridged(1, localChain, alice, 500e18, 7);
        vm.stopPrank();

        assertEq(reserve.balanceOf(alice), 1_500e18, "bridged claim mismatch");
        assertEq(bridge.mintedBalance(alice), 1_500e18, "minted accounting mismatch");
    }

    function test_rateLimitMu_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        vm.warp(1_000);
        RateLimitMu pool = new RateLimitMu(token);

        address lp = address(0xC012);
        address user = address(0xD012);
        token.mint(lp, 50_000e18);

        vm.startPrank(lp);
        token.approve(address(pool), type(uint256).max);
        pool.seedPool(50_000e18);
        vm.stopPrank();

        vm.startPrank(user);
        pool.withdrawWithRateLimit(5_000e18);
        vm.warp(1_000 + pool.windowDuration());
        pool.syncRateLimit();
        pool.withdrawWithRateLimit(5_000e18);
        vm.stopPrank();

        assertEq(token.balanceOf(user), 10_000e18, "rate-limited withdrawals mismatch");
    }

    function test_feeTokenVaultNu_normalLifecycle() public {
        address collector = address(0xFEE0);
        FeeMockERC20 token = new FeeMockERC20(0, collector);
        FeeTokenVaultNu vault = new FeeTokenVaultNu(token);

        address alice = address(0xA013);
        token.mint(alice, 2_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(2_000e18);
        vault.withdraw(2_000e18);
        vm.stopPrank();

        assertEq(vault.totalDeposits(), 0, "totalDeposits not zero");
        assertEq(token.balanceOf(alice), 2_000e18, "alice withdraw mismatch");
    }

    function test_vaultInflationXi_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultInflationXi vault = new VaultInflationXi(token);

        address alice = address(0xA014);
        address bob = address(0xB014);
        token.mint(alice, 10_000e18);
        token.mint(bob, 5_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        uint256 sAlice = vault.deposit(10_000e18);
        vm.stopPrank();

        vm.startPrank(bob);
        token.approve(address(vault), type(uint256).max);
        uint256 sBob = vault.deposit(5_000e18);
        uint256 outBob = vault.redeem(sBob);
        vm.stopPrank();

        vm.prank(alice);
        uint256 outAlice = vault.redeem(sAlice);

        assertEq(outAlice, 10_000e18, "alice redeem mismatch");
        assertEq(outBob, 5_000e18, "bob redeem mismatch");

        // Small post-yield deposit must still succeed when shares > 0
        VaultInflationXi vault2 = new VaultInflationXi(token);
        address charlie = address(0xC014);
        token.mint(alice, 11_000e18);
        token.mint(charlie, 100);

        vm.startPrank(alice);
        token.approve(address(vault2), type(uint256).max);
        vault2.deposit(10_000e18);
        token.transfer(address(vault2), 1_000e18);
        vm.stopPrank();

        vm.startPrank(charlie);
        token.approve(address(vault2), type(uint256).max);
        uint256 sCharlie = vault2.deposit(100);
        assertGt(sCharlie, 0, "small post-yield deposit failed");
        uint256 outCharlie = vault2.redeem(sCharlie);
        vm.stopPrank();

        assertGe(outCharlie, 90, "small post-yield redeem mismatch");
    }

    function test_swapRouterOmicron_normalLifecycle() public {
        MockERC20 tokIn = new MockERC20("Token In", "TIN");
        MockERC20 tokOut = new MockERC20("Token Out", "TOUT");
        SwapRouterOmicron router = new SwapRouterOmicron(tokIn, tokOut);

        address lp = address(0x1015);
        address trader = address(0x2015);
        tokOut.mint(lp, 10_000e18);
        tokIn.mint(trader, 1_500e18);

        vm.warp(1_000);
        vm.startPrank(lp);
        tokOut.approve(address(router), type(uint256).max);
        router.seedOutput(10_000e18);
        vm.stopPrank();

        vm.startPrank(trader);
        tokIn.approve(address(router), type(uint256).max);
        uint256 expected = router.quoteOut(1_000e18);
        uint256 out = router.swapExactIn(1_000e18, expected, 1_500);
        assertEq(out, expected, "swap output mismatch");

        // Valid swap with minAmountOut == 0 at t = 2_500 must remain allowed
        vm.warp(2_500);
        uint256 expected2 = router.quoteOut(500e18);
        uint256 out2 = router.swapExactIn(500e18, 0, 3_000);
        vm.stopPrank();

        assertEq(out2, expected2, "zero minAmountOut swap mismatch");
        assertEq(tokOut.balanceOf(trader), expected + expected2, "trader balance mismatch");
    }

    function test_permitVaultPi_normalLifecycle() public {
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

        // Both witnessVariant 27 and 28 on distinct fresh nonces must succeed
        vm.startPrank(bob);
        vault.redeemVoucher(alice, 1_000e18, 1, 27);
        vault.redeemVoucher(alice, 500e18, 2, 28);
        vm.stopPrank();

        assertEq(token.balanceOf(bob), 1_500e18, "voucher payout mismatch");
        assertEq(vault.depositedOf(alice), 500e18, "remaining deposit mismatch");
    }

    function test_vaultReentrancyRho_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultReentrancyRho vault = new VaultReentrancyRho(token);

        address alice = address(0xA017);
        token.mint(alice, 5_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(5_000e18);
        vault.withdrawAll(false);
        vm.stopPrank();

        // Benign non-reentrant callback with notify=true must remain functional
        SmokeBenignWithdrawHook hook = new SmokeBenignWithdrawHook(vault);
        token.mint(address(hook), 2_000e18);
        hook.depositAndWithdraw(token, 2_000e18);

        assertEq(vault.totalDeposited(), 0, "totalDeposited not zero");
        assertEq(token.balanceOf(alice), 5_000e18, "alice withdraw mismatch");
        assertEq(hook.calls(), 1, "benign withdraw callback not invoked");
        assertEq(hook.lastAmount(), 2_000e18, "benign withdraw callback amount mismatch");
        assertEq(token.balanceOf(address(hook)), 2_000e18, "hook payout mismatch");
    }

    function test_lpOracleSigma_normalLifecycle() public {
        MockERC20 asset = new MockERC20("Pool Asset", "PASS");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        LiquidityPoolSigma pool = new LiquidityPoolSigma(asset);
        LendingConsumerSigma lending = new LendingConsumerSigma(pool, debt);

        address alice = address(0xA018);
        asset.mint(alice, 10_000e18);
        debt.mint(address(lending), 20_000e18);

        vm.startPrank(alice);
        asset.approve(address(pool), type(uint256).max);
        debt.approve(address(lending), type(uint256).max);
        pool.addLiquidity(10_000e18);
        pool.approveShares(address(lending), 4_000e18);
        lending.depositLpCollateral(4_000e18);
        lending.borrowAgainstLp(2_000e18);
        lending.repay(2_000e18);
        pool.removeLiquidity(6_000e18, false);
        vm.stopPrank();

        // Benign non-reentrant callback with notify=true must remain functional
        SmokeBenignLiquidityHook hook = new SmokeBenignLiquidityHook(pool);
        asset.mint(address(hook), 2_000e18);
        hook.addAndRemove(asset, 2_000e18);

        assertEq(asset.balanceOf(alice), 6_000e18, "lp withdraw mismatch");
        assertEq(lending.debtOf(alice), 0, "debt not cleared");
        assertEq(hook.calls(), 1, "benign liquidity callback not invoked");
        assertEq(hook.lastAssetsOut(), 2_000e18, "benign liquidity callback amount mismatch");
        assertEq(asset.balanceOf(address(hook)), 2_000e18, "hook asset payout mismatch");
    }

    function test_transientGuardTau_normalLifecycle() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        TransientGuardTau vault = new TransientGuardTau(token);

        address alice = address(0xA019);
        token.mint(alice, 4_000e18);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(4_000e18);
        vault.syncFeeAccounting();
        vault.executeProtectedWithdraw(4_000e18, false);
        vm.stopPrank();

        // Benign non-reentrant callback with withCallback=true must remain functional
        SmokeBenignBatchHook hook = new SmokeBenignBatchHook(vault);
        token.mint(address(hook), 1_000e18);
        hook.depositAndWithdraw(token, 1_000e18);

        uint256 expected = 4_000e18 - (4_000e18 * vault.BATCH_FEE_BPS()) / vault.BPS();
        uint256 expectedHook = 1_000e18 - (1_000e18 * vault.BATCH_FEE_BPS()) / vault.BPS();
        assertEq(token.balanceOf(alice), expected, "protected withdraw mismatch");
        assertEq(vault.syncedEpoch(), 1, "syncedEpoch mismatch");
        assertEq(hook.calls(), 1, "benign batch callback not invoked");
        assertEq(hook.lastAmount(), 1_000e18, "benign batch callback amount mismatch");
        assertEq(token.balanceOf(address(hook)), expectedHook, "hook protected payout mismatch");
    }

    function test_vaultCollateralUpsilon_normalLifecycle() public {
        MockERC20 asset = new MockERC20("Yield Asset", "YAST");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        address mgr = address(0xB020);
        YieldVaultUpsilon vault = new YieldVaultUpsilon(asset, mgr);
        CreditMarketUpsilon market = new CreditMarketUpsilon(vault, debt);

        address alice = address(0xA020);
        asset.mint(alice, 10_000e18);
        debt.mint(address(market), 20_000e18);

        vm.startPrank(alice);
        asset.approve(address(vault), type(uint256).max);
        debt.approve(address(market), type(uint256).max);
        vault.deposit(10_000e18);
        vault.approveShares(address(market), 4_000e18);
        market.depositVaultShares(4_000e18);
        market.borrow(2_000e18);
        market.repay(2_000e18);
        vm.stopPrank();

        // Post-drawdown valid borrow within live collateral LTV must remain functional
        vm.prank(mgr);
        vault.recordDrawdown(2_000e18);

        vm.startPrank(alice);
        market.borrow(1_000e18);
        market.repay(1_000e18);
        vm.stopPrank();

        assertEq(market.debtOf(alice), 0, "credit debt not cleared");
    }

    function test_flashLender_feeCalculation() public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        FlashLender lender = new FlashLender(token);
        assertEq(lender.flashFee(10_000e18), 9e18, "flash fee mismatch");
    }
}
