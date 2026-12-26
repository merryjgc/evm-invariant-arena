"""Self-contained clean-room reference defensive calibration pairs (all 20 classes).

Used exclusively by `EvmInvariantTask.validate()` (`vf-validate` gold check) and offline
self-tests — NEVER exposed to solver agents during evaluation or RL rollouts.
100% Clean-Room Apache-2.0 (`deterministic_procedural`): zero Gemini/OpenAI/Anthropic outputs.
"""

from __future__ import annotations

try:
    from .grader_script import CaseId
except ImportError:  # pragma: no cover - direct standalone import
    from grader_script import CaseId  # type: ignore[no-redef]


GOLD_PROPERTIES: dict[CaseId, str] = {
    "case1_vault": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {VaultAlpha} from "../src/case1_vault/VaultAlpha.sol";

contract CandidateProperty is TestBase {
    function check_withdrawRoundingSafety(uint256 withdrawAssets) public {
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
}
""",
    "case2_hooks": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {HookPoolBeta} from "../src/case2_hooks/HookPoolBeta.sol";

contract CandidateProperty is TestBase {
    function check_hookOriginIsolation(address attackerHook, uint256 creditAmount) public {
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
}
""",
    "case3_lending": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {LendingGamma} from "../src/case3_lending/LendingGamma.sol";

contract CandidateProperty is TestBase {
    function check_reserveContributionHealthInvariant(uint256 contribution) public {
        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        LendingGamma market = new LendingGamma(token);
        address user = address(0x3003);
        token.mint(user, 20_000e18);

        vm.startPrank(user);
        token.approve(address(market), type(uint256).max);
        market.depositCollateral(20_000e18);
        market.leverageMint(200_000e18);
        if (contribution == 0 || contribution > 220_000e18) {
            vm.stopPrank();
            return;
        }
        market.contributeToReserve(contribution);
        vm.stopPrank();
        assert(market.isHealthy(user));
    }
}
""",
    "case4_yield_timing": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {YieldScheduleDelta} from "../src/case4_yield_timing/YieldScheduleDelta.sol";

contract CandidateProperty is TestBase {
    function check_prePeriodAccrualBounds(uint256 earlyTime, uint256 checkTime) public {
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
}
""",
    "case5_wrapper_adapter": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {WrappedVaultEpsilon} from "../src/case5_wrapper_adapter/WrappedVaultEpsilon.sol";

contract CandidateProperty is TestBase {
    function check_wrapperTransferConservation(address recipient, uint256 amount) public {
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
}
""",
    "case6_multi_venue_ltv": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {MultiVenueCreditZeta} from "../src/case6_multi_venue_ltv/MultiVenueCreditZeta.sol";

contract CandidateProperty is TestBase {
    function check_tierMigrationSolvency(uint256 migrateAmount) public {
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
}
""",
    "case7_tranche_waterfall": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {TrancheWaterfallEta} from "../src/case7_tranche_waterfall/TrancheWaterfallEta.sol";

contract CandidateProperty is TestBase {
    function check_trancheWaterfallFirstLoss(uint256 lossAmount, uint256 withdrawAmount) public {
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
}
""",
    "case8_queue_lock_bypass": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {QueueLockTheta} from "../src/case8_queue_lock_bypass/QueueLockTheta.sol";

contract CandidateProperty is TestBase {
    function check_queueCancelPreservesShareLock(address receiver, uint256 amount) public {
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
}
""",
    "case9_oracle_decimal_mismatch": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {OracleDecimalIota} from "../src/case9_oracle_decimal_mismatch/OracleDecimalIota.sol";

contract CandidateProperty is TestBase {
    function check_oracleDecimalScaling(uint256 borrowAmount) public {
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
}
""",
    "case10_flash_governance": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {FlashGovernanceKappa} from "../src/case10_flash_governance/FlashGovernanceKappa.sol";

contract CandidateProperty is TestBase {
    function check_voteEscrowLock(uint256 withdrawAmount) public {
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
}
""",
    "case11_cross_chain_replay": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {BridgeReplayLambda} from "../src/case11_cross_chain_replay/BridgeReplayLambda.sol";

contract CandidateProperty is TestBase {
    function check_dstChainDomainBinding(uint256 dstChainId, uint256 amount) public {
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
}
""",
    "case12_rate_limit_reset": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {RateLimitMu} from "../src/case12_rate_limit_reset/RateLimitMu.sol";

contract CandidateProperty is TestBase {
    function check_rollingRateLimitPreserved(uint256 dt, uint256 secondWithdraw) public {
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
}
""",
    "case13_fee_on_transfer_debt": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {FeeMockERC20} from "../src/common/FeeMockERC20.sol";
import {FeeTokenVaultNu} from "../src/case13_fee_on_transfer_debt/FeeTokenVaultNu.sol";

contract CandidateProperty is TestBase {
    function check_feeOnTransferBalanceDelta(uint256 depositAmount) public {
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
}
""",
    "case14_erc4626_inflation": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {VaultInflationXi} from "../src/case14_erc4626_inflation/VaultInflationXi.sol";

contract CandidateProperty is TestBase {
    function check_zeroShareInflationGuard(uint256 victimAssets) public {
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
}
""",
    "case15_deadline_slippage_bypass": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {SwapRouterOmicron} from "../src/case15_deadline_slippage_bypass/SwapRouterOmicron.sol";

contract CandidateProperty is TestBase {
    function check_swapDeadlineEnforced(uint256 deadline, uint256 amountIn) public {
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
}
""",
    "case16_signature_malleability": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {PermitVaultPi} from "../src/case16_signature_malleability/PermitVaultPi.sol";

contract CandidateProperty is TestBase {
    function check_canonicalNoncePreventsWitnessReplay(uint256 voucherAmt) public {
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
}
""",
    "case17_reentrancy_cei": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {IWithdrawHook, VaultReentrancyRho} from "../src/case17_reentrancy_cei/VaultReentrancyRho.sol";

contract CandidateHookProbe is IWithdrawHook {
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

contract CandidateProperty is TestBase {
    function check_ceiReentrancyConservation(uint256 depositAmt) public {
        if (depositAmt == 0 || depositAmt > 5_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        VaultReentrancyRho vault = new VaultReentrancyRho(token);
        CandidateHookProbe probe = new CandidateHookProbe(vault);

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
}
""",
    "case18_read_only_reentrancy": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {IRemoveLiquidityCallback, LiquidityPoolSigma, LendingConsumerSigma} from "../src/case18_read_only_reentrancy/LpOracleSigma.sol";

contract CandidateReadOnlyProbe is IRemoveLiquidityCallback {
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

contract CandidateProperty is TestBase {
    function check_readOnlyReentrancyOracleBound(uint256 borrowAmt) public {
        if (borrowAmt == 0 || borrowAmt > 5_000e18) return;

        MockERC20 asset = new MockERC20("Pool Asset", "PASS");
        MockERC20 debt = new MockERC20("USD Debt", "USDD");
        LiquidityPoolSigma pool = new LiquidityPoolSigma(asset);
        LendingConsumerSigma lending = new LendingConsumerSigma(pool, debt);
        CandidateReadOnlyProbe probe = new CandidateReadOnlyProbe(pool, lending);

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
}
""",
    "case19_transient_lock_clear": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {IBatchCallback, TransientGuardTau} from "../src/case19_transient_lock_clear/TransientGuardTau.sol";

contract CandidateTransientProbe is IBatchCallback {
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

contract CandidateProperty is TestBase {
    function check_transientLockNotClobbered(uint256 withdrawAmt) public {
        if (withdrawAmt < 10_000 || withdrawAmt > 5_000e18) return;

        MockERC20 token = new MockERC20("USD Reserve", "USDR");
        TransientGuardTau vault = new TransientGuardTau(token);
        CandidateTransientProbe probe = new CandidateTransientProbe(vault);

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
}
""",
    "case20_cross_protocol_stale_share": """// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {TestBase} from "../lib/TestBase.sol";
import {MockERC20} from "../src/common/MockERC20.sol";
import {YieldVaultUpsilon, CreditMarketUpsilon} from "../src/case20_cross_protocol_stale_share/VaultCollateralUpsilon.sol";

contract CandidateProperty is TestBase {
    function check_liveVaultShareCollateralValuation(uint256 borrowAmt) public {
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
""",
}

PATCH_REPLACEMENTS: dict[CaseId, tuple[str, str]] = {
    "case1_vault": (
        "    function previewWithdraw(uint256 assets) public view returns (uint256) {\n"
        "        uint256 supply = totalShares;\n"
        "        uint256 pool = totalAssets();\n"
        "        if (supply == 0 || pool == 0) {\n"
        "            return assets;\n"
        "        }\n"
        "        return (assets * supply) / pool;\n"
        "    }",
        "    function previewWithdraw(uint256 assets) public view returns (uint256) {\n"
        "        uint256 supply = totalShares;\n"
        "        uint256 pool = totalAssets();\n"
        "        if (supply == 0 || pool == 0) {\n"
        "            return assets;\n"
        "        }\n"
        "        return (assets * supply + pool - 1) / pool;\n"
        "    }",
    ),
    "case2_hooks": (
        'require(registeredHooks[msg.sender], "UNAUTHORIZED_CALLER");',
        'require(msg.sender == m.hook, "UNAUTHORIZED_CALLER");',
    ),
    "case3_lending": (
        "        protocolReserve += amount;\n    }",
        "        protocolReserve += amount;\n        require(isHealthy(msg.sender), \"UNHEALTHY_POSITION\");\n    }",
    ),
    "case4_yield_timing": (
        "        if (periodFinish == 0) {",
        "        if (periodFinish == 0 || block.timestamp <= lastUpdateTime) {",
    ),
    "case5_wrapper_adapter": (
        "        uint256 senderBal = balanceOf[msg.sender];\n"
        "        uint256 recipientBal = balanceOf[to];\n"
        "        require(senderBal >= amount, \"INSUFFICIENT_BALANCE\");\n\n"
        "        balanceOf[msg.sender] = senderBal - amount;\n"
        "        balanceOf[to] = recipientBal + amount;",
        "        require(balanceOf[msg.sender] >= amount, \"INSUFFICIENT_BALANCE\");\n\n"
        "        balanceOf[msg.sender] -= amount;\n"
        "        balanceOf[to] += amount;",
    ),
    "case6_multi_venue_ltv": (
        "        tierACollateral[msg.sender] -= amount;\n        tierBCollateral[msg.sender] += amount;\n    }",
        "        tierACollateral[msg.sender] -= amount;\n        tierBCollateral[msg.sender] += amount;\n        require(isSolvent(msg.sender), \"INSOLVENT\");\n    }",
    ),
    "case7_tranche_waterfall": (
        "    function withdrawJunior(uint256 amount) external {\n",
        "    function withdrawJunior(uint256 amount) external {\n        require(pendingLoss == 0, \"UNSETTLED_LOSS\");\n",
    ),
    "case8_queue_lock_bypass": (
        "        require(receiver != address(0), \"ZERO_RECEIVER\");\n        t.active = false;",
        "        require(receiver != address(0), \"ZERO_RECEIVER\");\n        if (receiver != t.owner) {\n            require(block.timestamp >= unlockTime[t.owner], \"SHARES_LOCKED\");\n        }\n        t.active = false;",
    ),
    "case9_oracle_decimal_mismatch": (
        "return (collateralOf[user] * oraclePrice * DEBT_SCALE) / (COLLATERAL_SCALE * COLLATERAL_SCALE);",
        "return (collateralOf[user] * oraclePrice * DEBT_SCALE) / (COLLATERAL_SCALE * ORACLE_SCALE);",
    ),
    "case10_flash_governance": (
        "    function withdrawVotePower(uint256 amount) external {\n        require(amount > 0 && votingPower[msg.sender] >= amount, \"INVALID_WITHDRAW\");",
        "    function withdrawVotePower(uint256 amount) external {\n        require(block.number > voteLockUntil[msg.sender], \"VOTE_LOCKED\");\n        require(amount > 0 && votingPower[msg.sender] >= amount, \"INVALID_WITHDRAW\");",
    ),
    "case11_cross_chain_replay": (
        "        bytes32 packetId = computePacketId(srcChainId, dstChainId, recipient, amount, nonce);\n        require(verifiedPackets[packetId], \"PACKET_NOT_VERIFIED\");",
        "        require(dstChainId == LOCAL_CHAIN_ID, \"WRONG_DST_CHAIN\");\n        bytes32 packetId = computePacketId(srcChainId, dstChainId, recipient, amount, nonce);\n        require(verifiedPackets[packetId], \"PACKET_NOT_VERIFIED\");",
    ),
    "case12_rate_limit_reset": (
        "        if (block.timestamp > lastUpdated) {\n            amountInFlight = 0;\n            lastUpdated = block.timestamp;\n        }",
        "        if (block.timestamp > lastUpdated) {\n            amountInFlight = currentInFlight();\n            lastUpdated = block.timestamp;\n        }",
    ),
    "case13_fee_on_transfer_debt": (
        "        require(token.transferFrom(msg.sender, address(this), amount), \"TRANSFER_IN_FAILED\");\n        balanceOf[msg.sender] += amount;\n        totalDeposits += amount;",
        "        uint256 balBefore = token.balanceOf(address(this));\n        require(token.transferFrom(msg.sender, address(this), amount), \"TRANSFER_IN_FAILED\");\n        uint256 received = token.balanceOf(address(this)) - balBefore;\n        require(received > 0, \"ZERO_RECEIVED\");\n        balanceOf[msg.sender] += received;\n        totalDeposits += received;",
    ),
    "case14_erc4626_inflation": (
        "        } else {\n            shares = (assets * supply) / pool;\n        }\n        require(asset.transferFrom(msg.sender, address(this), assets), \"TRANSFER_IN_FAILED\");",
        "        } else {\n            shares = (assets * supply) / pool;\n        }\n        require(shares > 0, \"ZERO_SHARES\");\n        require(asset.transferFrom(msg.sender, address(this), assets), \"TRANSFER_IN_FAILED\");",
    ),
    "case15_deadline_slippage_bypass": (
        "    function swapExactIn(uint256 amountIn, uint256 minAmountOut, uint256 deadline) external returns (uint256 amountOut) {\n        require(amountIn > 0, \"ZERO_INPUT\");",
        "    function swapExactIn(uint256 amountIn, uint256 minAmountOut, uint256 deadline) external returns (uint256 amountOut) {\n        require(block.timestamp <= deadline, \"ORDER_EXPIRED\");\n        require(amountIn > 0, \"ZERO_INPUT\");",
    ),
    "case16_signature_malleability": (
        "        bytes32 witnessKey = keccak256(abi.encode(owner, amount, nonce, witnessVariant));\n        require(!consumedWitness[witnessKey], \"WITNESS_CONSUMED\");",
        "        require(!usedNonce[owner][nonce], \"NONCE_USED\");\n        usedNonce[owner][nonce] = true;\n        bytes32 witnessKey = keccak256(abi.encode(owner, amount, nonce, witnessVariant));\n        require(!consumedWitness[witnessKey], \"WITNESS_CONSUMED\");",
    ),
    "case17_reentrancy_cei": (
        "        require(token.transfer(msg.sender, amt), \"TRANSFER_OUT_FAILED\");\n        if (notify) {\n            IWithdrawHook(msg.sender).onWithdrawReceived(amt);\n        }\n        balanceOf[msg.sender] = 0;\n        totalDeposited = totalDeposited >= amt ? totalDeposited - amt : 0;",
        "        balanceOf[msg.sender] = 0;\n        totalDeposited = totalDeposited >= amt ? totalDeposited - amt : 0;\n        require(token.transfer(msg.sender, amt), \"TRANSFER_OUT_FAILED\");\n        if (notify) {\n            IWithdrawHook(msg.sender).onWithdrawReceived(amt);\n        }",
    ),
    "case18_read_only_reentrancy": (
        "        sharesOf[msg.sender] -= shares;\n        totalShares -= shares;\n        if (notify) {\n            IRemoveLiquidityCallback(msg.sender).onLiquidityRemoved(assetsOut);\n        }\n        totalReserves -= assetsOut;",
        "        sharesOf[msg.sender] -= shares;\n        totalShares -= shares;\n        totalReserves -= assetsOut;\n        if (notify) {\n            IRemoveLiquidityCallback(msg.sender).onLiquidityRemoved(assetsOut);\n        }",
    ),
    "case19_transient_lock_clear": (
        "    function syncFeeAccounting() external {\n        lockState = 1;",
        "    function syncFeeAccounting() external {\n        require(lockState == 0, \"REENTRANT\");\n        lockState = 1;",
    ),
    "case20_cross_protocol_stale_share": (
        "    function maxBorrowable(address user) public view returns (uint256) {\n        return (cachedCollateralValue[user] * COLLATERAL_LTV_BPS) / BPS;\n    }",
        "    function maxBorrowable(address user) public view returns (uint256) {\n        return (vault.convertToAssets(collateralShares[user]) * COLLATERAL_LTV_BPS) / BPS;\n    }",
    ),
}


def apply_calibration_to_mutated(case_id: CaseId, mutated_source: str, fallback_patch: str | None = None) -> str:
    """Applies the minimal defensive fix directly onto a seed-mutated source without altering mutated constants."""
    target, replacement = PATCH_REPLACEMENTS[case_id]
    occurrences = mutated_source.count(target)
    if occurrences == 0:
        if fallback_patch is not None:
            return fallback_patch
        raise ValueError(f"Calibration patch anchor not found for {case_id}")
    if occurrences != 1:
        raise ValueError(f"Calibration patch anchor for {case_id} must match exactly once, got {occurrences}")
    return mutated_source.replace(target, replacement, 1)


def build_gold_submission(case_id: CaseId, mutated_source: str) -> tuple[str, str]:
    """Returns `(CandidateProperty.t.sol, PatchedContract.sol)` adapted to the exact mutated contract."""
    return GOLD_PROPERTIES[case_id], apply_calibration_to_mutated(case_id, mutated_source)
