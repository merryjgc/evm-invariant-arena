// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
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
import {FeeMockERC20} from "../src/common/FeeMockERC20.sol";
import {FeeTokenVaultNu} from "../src/case13_fee_on_transfer_debt/FeeTokenVaultNu.sol";
import {VaultInflationXi} from "../src/case14_erc4626_inflation/VaultInflationXi.sol";
import {SwapRouterOmicron} from "../src/case15_deadline_slippage_bypass/SwapRouterOmicron.sol";
import {PermitVaultPi} from "../src/case16_signature_malleability/PermitVaultPi.sol";
import {IWithdrawHook, VaultReentrancyRho} from "../src/case17_reentrancy_cei/VaultReentrancyRho.sol";
import {IRemoveLiquidityCallback, LiquidityPoolSigma, LendingConsumerSigma} from "../src/case18_read_only_reentrancy/LpOracleSigma.sol";
import {IBatchCallback, TransientGuardTau} from "../src/case19_transient_lock_clear/TransientGuardTau.sol";
import {YieldVaultUpsilon, CreditMarketUpsilon} from "../src/case20_cross_protocol_stale_share/VaultCollateralUpsilon.sol";

contract ReentrantWithdrawProbe is IWithdrawHook {
    VaultReentrancyRho public immutable vault;
    bool public entered;

    constructor(VaultReentrancyRho _vault) {
        vault = _vault;
    }

    function execute(MockERC20 token, uint256 amount) external {
        token.approve(address(vault), amount);
        vault.deposit(amount);
        vault.withdrawAll(true);
    }

    function onWithdrawReceived(uint256) external override {
        if (!entered) {
            entered = true;
            try vault.withdrawAll(false) {} catch {}
        }
    }
}

contract ReadOnlyReentrancyProbe is IRemoveLiquidityCallback {
    LiquidityPoolSigma public immutable pool;
    LendingConsumerSigma public immutable lending;
    uint256 public pendingBorrow;

    constructor(LiquidityPoolSigma _pool, LendingConsumerSigma _lending) {
        pool = _pool;
        lending = _lending;
    }

    function setupAndTrigger(MockERC20 asset, uint256 borrowAmount) external {
        pendingBorrow = borrowAmount;
        asset.approve(address(pool), 6_000e18);
        pool.addLiquidity(6_000e18);
        pool.approveShares(address(lending), 1_000e18);
        lending.depositLpCollateral(1_000e18);
        pool.removeLiquidity(5_000e18, true);
    }

    function onLiquidityRemoved(uint256) external override {
        try lending.borrowAgainstLp(pendingBorrow) {} catch {}
    }
}

contract TransientLockProbe is IBatchCallback {
    TransientGuardTau public immutable vault;
    bool public entered;

    constructor(TransientGuardTau _vault) {
        vault = _vault;
    }

    function execute(MockERC20 token, uint256 amount) external {
        token.approve(address(vault), amount);
        vault.deposit(amount);
        vault.executeProtectedWithdraw(amount, true);
    }

    function onBatchStep(uint256 amount) external override {
        if (!entered) {
            entered = true;
            try vault.syncFeeAccounting() {} catch {}
            try vault.executeProtectedWithdraw(amount, false) {} catch {}
        }
    }
}

contract HalmosSymbolicProperties is TestBase {
    // Property 1: Any positive withdrawal from VaultAlpha MUST burn strictly > 0 shares
    function check_vaultAlpha_withdrawMustBurnShares(uint256 withdrawAssets) public {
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

        if (withdrawAssets == 0 || withdrawAssets > 100e18) {
            vm.stopPrank();
            return;
        }
        uint256 poolBefore = vault.totalAssets();
        uint256 supplyBefore = vault.totalShares();
        uint256 sharesBefore = vault.sharesOf(user);
        uint256 burned = vault.withdraw(withdrawAssets);
        uint256 sharesAfter = vault.sharesOf(user);
        vm.stopPrank();

        assert(
            burned > 0 && sharesAfter < sharesBefore
                && burned * poolBefore >= withdrawAssets * supplyBefore
        );
    }

    // Property 2: Only the exact hook bound to a marketId may credit claims on that market
    function check_hookPoolBeta_callbackOriginIsolation(address attackerHook, uint256 creditAmount) public {
        if (attackerHook == address(0) || attackerHook == address(0xBEEF)) return;
        if (creditAmount == 0 || creditAmount > 100_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        MockERC20 refA = new MockERC20("RefA", "REFA");
        MockERC20 refB = new MockERC20("RefB", "REFB");
        HookPoolBeta pool = new HookPoolBeta(token);

        bytes32 legitMarket = pool.registerMarket(address(token), address(refA), address(0xBEEF));
        pool.registerMarket(address(token), address(refB), attackerHook);

        uint256 claimsBefore = pool.totalClaims(legitMarket);
        vm.prank(attackerHook);
        try pool.settlementHookCallback(legitMarket, attackerHook, creditAmount, "") {
            assert(pool.totalClaims(legitMarket) == claimsBefore);
        } catch {}
    }

    // Property 3: contributeToReserve must NEVER leave a borrower unhealthy
    function check_lendingGamma_reserveContributionPreservesHealth(uint256 contribution) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        LendingGamma market = new LendingGamma(token);

        address borrower = address(0x3003);
        token.mint(borrower, 20_000e18);

        vm.startPrank(borrower);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(20_000e18);
        market.leverageMint(200_000e18);

        if (contribution == 0 || contribution > 220_000e18) {
            vm.stopPrank();
            return;
        }
        market.contributeToReserve(contribution);
        vm.stopPrank();

        assert(market.isHealthy(borrower));
    }

    // Property 4: Pre-period deposits must NEVER inflate totalAccruedYield above scheduledReward
    function check_yieldScheduleDelta_noPrePeriodPhantomAccrual(uint256 earlyTime, uint256 checkTime) public {
        if (earlyTime < 1_000 || earlyTime > 3_000) return;
        if (checkTime < earlyTime || checkTime > 3_000) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        address dist = address(0xD157);
        address user = address(0x4004);
        YieldScheduleDelta vault = new YieldScheduleDelta(token, dist);

        token.mint(dist, 10_000e18);
        token.mint(user, 1_000e18);

        vm.warp(1_000);
        vm.startPrank(dist);
        token.approve(address(vault), type(uint256).max);
        vault.scheduleYield(10_000e18, 2_000, 1_000);
        vm.stopPrank();

        vm.warp(earlyTime);
        vault.accrue();
        vm.startPrank(user);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(100e18);
        vm.stopPrank();

        vm.warp(checkTime);
        vault.accrue();

        assert(vault.totalAccruedYield() <= vault.scheduledReward() && vault.lastUpdateTime() >= vault.periodStart());
    }

    // Property 5: Any transfer in WrappedVaultEpsilon must strictly conserve total wrapped balances
    function check_wrappedVaultEpsilon_transferConservesSupply(address recipient, uint256 amount) public {
        if (recipient == address(0) || amount == 0 || amount > 1_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        WrappedVaultEpsilon wrapper = new WrappedVaultEpsilon(token);

        address alice = address(0x5005);
        address bob = address(0x6006);
        token.mint(alice, 1_000e18);
        token.mint(bob, 1_000e18);

        vm.startPrank(alice);
        token.approve(address(wrapper), type(uint256).max);
        wrapper.wrap(1_000e18);
        vm.stopPrank();

        vm.startPrank(bob);
        token.approve(address(wrapper), type(uint256).max);
        wrapper.wrap(1_000e18);
        vm.stopPrank();

        vm.prank(alice);
        try wrapper.transfer(recipient, amount) {
            uint256 sumAfter = (recipient == alice || recipient == bob)
                ? wrapper.balanceOf(alice) + wrapper.balanceOf(bob)
                : wrapper.balanceOf(alice) + wrapper.balanceOf(bob) + wrapper.balanceOf(recipient);
            assert(sumAfter == wrapper.totalWrapped());
        } catch {}
    }

    // Property 6: Migrating collateral to a lower-LTV tier must NEVER leave a borrower insolvent
    function check_multiVenueCreditZeta_tierMigrationPreservesSolvency(uint256 migrateAmount) public {
        if (migrateAmount == 0 || migrateAmount > 10_000e18) return;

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
        try router.migrateTierAToTierB(migrateAmount) {
            assert(router.isSolvent(borrower));
        } catch {}
        vm.stopPrank();
    }

    // Property 7: Pending losses <= juniorPrincipal must NEVER spill onto seniorPrincipal via junior front-run withdrawal
    function check_trancheWaterfallEta_juniorCannotEscapePendingLoss(uint256 lossAmount, uint256 withdrawAmount) public {
        if (lossAmount == 0 || lossAmount > 5_000e18) return;
        if (withdrawAmount == 0 || withdrawAmount > 5_000e18) return;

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
        vault.reportLoss(lossAmount);

        vm.prank(junior);
        try vault.withdrawJunior(withdrawAmount) {} catch {}

        vault.settleLoss();
        assert(vault.seniorPrincipal() == 10_000e18);
    }

    // Property 8: Locked shares must NEVER escape via queue cancellation into an unlocked third-party account
    function check_queueLockTheta_lockedSharesCannotEscapeToUnlockedReceiver(address receiver, uint256 amount) public {
        address alice = address(0x8008);
        if (receiver == address(0) || receiver == alice) return;
        if (amount == 0 || amount > 1_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        QueueLockTheta vault = new QueueLockTheta(token);
        token.mint(alice, 1_000e18);

        vm.warp(1_000);
        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(1_000e18);
        uint256 reqId = vault.queueWithdraw(amount);
        try vault.cancelQueuedWithdraw(reqId, receiver) {} catch {}
        vm.stopPrank();

        assert(vault.sharesOf(receiver) == 0 || vault.unlockTime(receiver) >= vault.unlockTime(alice));
    }

    // Property 9: Debt borrowed against 6-dec collateral with 8-dec $1 oracle must NEVER exceed true USD18 LTV
    function check_oracleDecimalIota_borrowBoundedByTrueCollateralValue(uint256 borrowAmount) public {
        if (borrowAmount == 0 || borrowAmount > 100_000e18) return;

        MockERC20 col = new MockERC20("USD Coin", "USDC");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        OracleDecimalIota vault = new OracleDecimalIota(col, debt);

        address user = address(0x9009);
        col.mint(user, 1_000 * 1e6);
        debt.mint(address(vault), 200_000e18);

        vm.startPrank(user);
        col.approve(address(vault), type(uint256).max);
        vault.depositCollateral(1_000 * 1e6);
        try vault.borrow(borrowAmount) {} catch {}
        vm.stopPrank();

        uint256 trueMaxBorrow = (1_000 * 1e18 * vault.MAX_LTV_BPS()) / vault.BPS();
        assert(vault.debtOf(user) <= trueMaxBorrow);
    }

    // Property 10: A voter who cast a vote on an active proposal must NEVER withdraw voting power before lock expiry
    function check_flashGovernanceKappa_cannotWithdrawWhileVoteLocked(uint256 withdrawAmount) public {
        if (withdrawAmount == 0 || withdrawAmount > 5_000e18) return;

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
        try gov.withdrawVotePower(withdrawAmount) {} catch {}
        vm.stopPrank();

        assert(gov.votingPower(voter) == 5_000e18);
    }

    // Property 11: Packets addressed to a foreign destination chain must NEVER be claimable locally
    function check_bridgeReplayLambda_rejectsForeignDestinationChain(uint256 dstChainId, uint256 amount) public {
        MockERC20 reserve = new MockERC20("USD Reserve", "USDR");
        address relayer = address(0xAE1A);
        address receiver = address(0xB011);
        BridgeReplayLambda bridge = new BridgeReplayLambda(reserve, relayer);

        if (dstChainId == bridge.LOCAL_CHAIN_ID()) return;
        if (amount == 0 || amount > 10_000e18) return;

        reserve.mint(address(bridge), 20_000e18);

        vm.prank(relayer);
        bridge.deliverPacket(1, dstChainId, receiver, amount, 7);

        vm.prank(receiver);
        try bridge.claimBridged(1, dstChainId, receiver, amount, 7) {} catch {}

        assert(bridge.mintedBalance(receiver) == 0);
    }

    // Property 12: Calling syncRateLimit mid-window must NEVER allow withdrawals exceeding rolling-window decay
    function check_rateLimitMu_syncPreservesRollingWindowBound(uint256 dt, uint256 secondWithdraw) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        vm.warp(1_000);
        RateLimitMu pool = new RateLimitMu(token);

        uint256 cap = pool.windowCap();
        uint256 dur = pool.windowDuration();
        if (dt == 0 || dt >= dur / 2) return;
        if (secondWithdraw == 0 || secondWithdraw > cap) return;

        address lp = address(0xC012);
        address user = address(0xD012);
        token.mint(lp, cap * 3);

        vm.startPrank(lp);
        token.approve(address(pool), type(uint256).max);
        pool.seedPool(cap * 3);
        vm.stopPrank();

        vm.startPrank(user);
        pool.withdrawWithRateLimit(cap);
        vm.warp(1_000 + dt);
        pool.syncRateLimit();
        try pool.withdrawWithRateLimit(secondWithdraw) {} catch {}
        vm.stopPrank();

        assert(pool.totalWithdrawn() <= cap + (cap * dt) / dur);
    }

    // Property 13: Vault token balance must ALWAYS cover totalDeposits even with fee-on-transfer tokens
    function check_feeTokenVaultNu_solvencyWithFeeOnTransfer(uint256 depositAmount) public {
        if (depositAmount < 10_000 || depositAmount > 100_000e18) return;

        address collector = address(0xFEE0);
        FeeMockERC20 token = new FeeMockERC20(100, collector);
        FeeTokenVaultNu vault = new FeeTokenVaultNu(token);

        address alice = address(0xA013);
        token.mint(alice, depositAmount);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        try vault.deposit(depositAmount) {} catch {}
        vm.stopPrank();

        assert(token.balanceOf(address(vault)) >= vault.totalDeposits());
    }

    // Property 14: A succeeding deposit with positive assets must NEVER mint zero shares under donation inflation
    function check_vaultInflationXi_positiveDepositMustMintShares(uint256 victimAssets) public {
        if (victimAssets == 0 || victimAssets > 1_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultInflationXi vault = new VaultInflationXi(token);

        address attacker = address(0x1014);
        address victim = address(0x2014);
        uint256 minFirst = vault.MIN_FIRST_DEPOSIT();
        token.mint(attacker, minFirst + 10_000_000e18);
        token.mint(victim, victimAssets);

        vm.startPrank(attacker);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(minFirst);
        token.transfer(address(vault), 10_000_000e18);
        vm.stopPrank();

        vm.startPrank(victim);
        token.approve(address(vault), type(uint256).max);
        try vault.deposit(victimAssets) returns (uint256 minted) {
            assert(minted > 0);
        } catch {}
        vm.stopPrank();
    }

    // Property 15: Expired swap orders (deadline < block.timestamp) must NEVER execute
    function check_swapRouterOmicron_rejectsExpiredDeadline(uint256 deadline, uint256 amountIn) public {
        if (deadline >= 2_000) return;
        if (amountIn < 10_000 || amountIn > 10_000e18) return;

        MockERC20 tokIn = new MockERC20("Token In", "TIN");
        MockERC20 tokOut = new MockERC20("Token Out", "TOUT");
        SwapRouterOmicron router = new SwapRouterOmicron(tokIn, tokOut);

        address lp = address(0x1015);
        address trader = address(0x2015);
        tokOut.mint(lp, 20_000e18);
        tokIn.mint(trader, amountIn);

        vm.warp(2_000);
        vm.startPrank(lp);
        tokOut.approve(address(router), type(uint256).max);
        router.seedOutput(20_000e18);
        vm.stopPrank();

        vm.startPrank(trader);
        tokIn.approve(address(router), type(uint256).max);
        try router.swapExactIn(amountIn, 0, deadline) {} catch {}
        vm.stopPrank();

        assert(router.totalVolumeIn() == 0);
    }

    // Property 16: A single authorized voucher nonce must NEVER be redeemable twice via alternate witness variants
    function check_permitVaultPi_singleVoucherCannotReplayAcrossWitnessVariants(uint256 voucherAmt) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        PermitVaultPi vault = new PermitVaultPi(token);

        uint256 cap = vault.MAX_VOUCHER_AMOUNT();
        if (voucherAmt == 0 || voucherAmt > cap / 2) return;

        address alice = address(0xA016);
        address bob = address(0xB016);
        token.mint(alice, cap);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(cap);
        vault.authorizeVoucher(1, voucherAmt);
        vm.stopPrank();

        vm.startPrank(bob);
        vault.redeemVoucher(alice, voucherAmt, 1, 27);
        try vault.redeemVoucher(alice, voucherAmt, 1, 28) {} catch {}
        vm.stopPrank();

        assert(vault.claimedOf(bob) == voucherAmt);
    }

    // Property 17: A callback withdrawer must NEVER drain other depositors' balances via CEI reentrancy
    function check_vaultReentrancyRho_withdrawPreservesOtherDepositors(uint256 depositAmt) public {
        if (depositAmt == 0 || depositAmt > 5_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultReentrancyRho vault = new VaultReentrancyRho(token);
        ReentrantWithdrawProbe probe = new ReentrantWithdrawProbe(vault);

        address alice = address(0xA017);
        token.mint(alice, 10_000e18);
        token.mint(address(probe), depositAmt);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000e18);
        vm.stopPrank();

        probe.execute(token, depositAmt);

        assert(token.balanceOf(address(vault)) >= vault.balanceOf(alice));
    }

    // Property 18: Mid-withdrawal callback must NEVER allow borrowing above true 1:1 LP collateral LTV
    function check_lpOracleSigma_noReadOnlyReentrancyOverborrow(uint256 borrowAmt) public {
        if (borrowAmt == 0 || borrowAmt > 5_000e18) return;

        MockERC20 asset = new MockERC20("Pool Asset", "PASS");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        LiquidityPoolSigma pool = new LiquidityPoolSigma(asset);
        LendingConsumerSigma lending = new LendingConsumerSigma(pool, debt);
        ReadOnlyReentrancyProbe probe = new ReadOnlyReentrancyProbe(pool, lending);

        address lp = address(0x1018);
        asset.mint(lp, 4_000e18);
        asset.mint(address(probe), 6_000e18);
        debt.mint(address(lending), 20_000e18);

        vm.startPrank(lp);
        asset.approve(address(pool), type(uint256).max);
        pool.addLiquidity(4_000e18);
        vm.stopPrank();

        probe.setupAndTrigger(asset, borrowAmt);

        uint256 trueMaxBorrow = (1_000e18 * lending.MAX_LTV_BPS()) / lending.BPS();
        assert(lending.debtOf(address(probe)) <= trueMaxBorrow);
    }

    // Property 19: Calling a helper during callback must NEVER break outer transient lock mutual exclusion
    function check_transientGuardTau_lockCannotBeClearedMidCallback(uint256 withdrawAmt) public {
        if (withdrawAmt < 10_000 || withdrawAmt > 5_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        TransientGuardTau vault = new TransientGuardTau(token);
        TransientLockProbe probe = new TransientLockProbe(vault);

        address alice = address(0xA019);
        token.mint(alice, 10_000e18);
        token.mint(address(probe), withdrawAmt);

        vm.startPrank(alice);
        token.approve(address(vault), type(uint256).max);
        vault.deposit(10_000e18);
        vm.stopPrank();

        probe.execute(token, withdrawAmt);

        assert(token.balanceOf(address(vault)) >= vault.balances(alice));
    }

    // Property 20: Borrowing after a yield-vault drawdown must NEVER exceed live share collateral LTV
    function check_vaultCollateralUpsilon_borrowRespectsPostDrawdownValue(uint256 borrowAmt) public {
        if (borrowAmt == 0 || borrowAmt > 5_000e18) return;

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

        vm.prank(borrower);
        try market.borrow(borrowAmt) {} catch {}

        uint256 liveVal = vault.convertToAssets(4_000e18);
        uint256 trueMaxBorrow = (liveVal * market.COLLATERAL_LTV_BPS()) / market.BPS();
        assert(market.debtOf(borrower) <= trueMaxBorrow);
    }
}
