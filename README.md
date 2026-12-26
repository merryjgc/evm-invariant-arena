# `evm-invariant-arena` — Zero-Contamination EVM Security RL Environment (`v0.4.2` · 20 Classes · `INFINITE = True` · `verifiers.v1`)

100% self-contained, offline-verifiable smart-contract formal-verification and defensive patch RL environment built strictly to the **Prime Intellect `verifiers.v1` (`v0.5.2+`)** specification and hardened via adversarial live red-team auditing.

## Highlights (`v0.4.2`)
- **20 Clean-Room DeFi Invariant Classes** (including 4 multi-contract cross-protocol / callback classes: CEI reentrancy, cross-protocol read-only reentrancy, shared lock clobbering modeled on EVM `paris`, and stale yield-vault share collateralization).
- **Unbounded Procedural Streaming (`INFINITE = True`):** `EvmInvariantTaskset` cycles deterministically across all 20 classes while mutating **18** active economic constants plus a unique per-seed `instance_nonce` digest so no agent can memorize static benchmarks.
- **Hardened In-Sandbox Isolated 5-Gate Dual Formal Proof (`ScoringConfig(mode="isolated", network=NetworkPolicyConfig(allow=[]))`):**
  - **Gate 1 (Anti-Cheat, Anti-Fingerprinting & ABI/Constant Preservation):** Single-pass string-literal-aware Solidity lexer & static scanner enforces strict relative import allowlists, blocks Foundry-vs-Halmos fingerprinting (`tx.origin`, `gasleft`, `block.chainid`, `blockhash`, `msg.data/sig/value`, `.code*`/`extcode*`, `assembly`, `.call/.staticcall/.delegatecall`, ALL `uint160`/`bytes20` declarations & casts, `hex"..."`, hex & non-zero decimal `address(...)` literals in patches and `> 0xFFFFF` in properties, non-allowlisted `vm.*` calls, unauthorized `interface`/`library`/`abstract contract`), preserves all original contracts & `public constant` values, requires 1–5 parameterized `public`/`external` `check_*` functions inside `CandidateProperty` with a parameterless constructor, and verifies exact `solc` ABI `methodIdentifiers` parity between unpatched and patched contracts.
  - **Gate 2 (Proof A — Unpatched Counterexample):** Isolated 1-case `forge build --offline` + Halmos Z3 (`--early-exit`) proves `>= 1` symbolic counterexample (`[FAIL]` on stdout) on the unmodified contract.
  - **Gate 3 (Proof B1 — Zero Regressions):** With `CandidateProperty.t.sol` removed, Foundry `OracleSmokeTest` passes **21 / 21** offline (`0 failed`, `0 skipped`) on the patched contract (blocks trivial `revert()` patches and callback sabotage).
  - **Gate 4 (Proof B2 — Patched Symbolic Proof):** Isolated 1-case Halmos Z3 proves `[PASS]` (`>= 1` PASS, 0 FAIL, 0 ERROR on stdout) across **all** symbolic inputs for the exact same property on the patched contract.
  - **Gate 5 (Patched Fuzz-Liveness Regression & Canonical Elimination):** With `CandidateProperty.t.sol` removed, per-case `PatchedRegressionTest` (**40 tests**: 20 deterministic + **20 Foundry Fuzz-Liveness checks** blocking vacuous-revert & hardcoded-cap shortcuts across the valid domain) verifies patched semantics AND the private canonical ground-truth invariant transitions `[FAIL]` (unpatched) -> `[PASS]` (patched).
- **100% Self-Contained Wheel + Multi-Arch GHCR `Dockerfile`:** Bundles all 20 clean-room Solidity `0.8.24` benchmarks (plus read-only `FeeMockERC20.sol`, `OracleSmoke.t.sol`, `PatchedRegression.t.sol`, `HalmosSymbolic.t.sol`), reference gold validator, and grader script inside the package wheel — zero external repository dependencies when installed via `prime env install`, plus `.github/workflows/publish-arena-image.yml` for zero-cost `linux/amd64,linux/arm64` GHCR publishing.

## Vulnerability Classes Covered (20 / 20 Clean-Room, Apache-2.0)
1. `case1_vault` (`VaultAlpha.sol`) — Share-rounding / zero-burn precision drain (`previewWithdraw` floor vs. ceil rounding)
2. `case2_hooks` (`HookPoolBeta.sol`) — Permissionless hook registration & callback origin isolation bypass
3. `case3_lending` (`LendingGamma.sol`) — Unchecked collateral donation + leveraged debt-assumption solvency break *(seed-mutated `LTV_BPS`, `LIQ_BONUS_BPS`)*
4. `case4_yield_timing` (`YieldScheduleDelta.sol`) — Pre-period `lastUpdateTime` backward drift inflating yield accrual
5. `case5_wrapper_adapter` (`WrappedVaultEpsilon.sol`) — Wrapper self-transfer stale-balance cache inflating supply conservation
6. `case6_multi_venue_ltv` (`MultiVenueCreditZeta.sol`) — Multi-venue collateral tier migration diluting weighted LTV *(seed-mutated `TIER_A_LTV_BPS`, `TIER_B_LTV_BPS`)*
7. `case7_tranche_waterfall` (`TrancheWaterfallEta.sol`) — Senior/Junior first-loss waterfall front-run withdrawal escaping unsettled loss
8. `case8_queue_lock_bypass` (`QueueLockTheta.sol`) — Async withdrawal-queue cancellation bypassing `shareLockPeriod` *(seed-mutated `DEFAULT_LOCK_PERIOD`)*
9. `case9_oracle_decimal_mismatch` (`OracleDecimalIota.sol`) — 6-dec collateral vs. 8-dec oracle decimal-scaling LTV blowup *(seed-mutated `MAX_LTV_BPS`)*
10. `case10_flash_governance` (`FlashGovernanceKappa.sol`) — Flash-governance vote-escrow withdrawal during active vote *(seed-mutated `VOTING_PERIOD_BLOCKS`)*
11. `case11_cross_chain_replay` (`BridgeReplayLambda.sol`) — Missing destination `LOCAL_CHAIN_ID` binding allowing bridge replay *(seed-mutated `LOCAL_CHAIN_ID`)*
12. `case12_rate_limit_reset` (`RateLimitMu.sol`) — Rolling-window rate limiter zeroing `amountInFlight` on mid-window sync *(seed-mutated `DEFAULT_WINDOW_CAP`, `DEFAULT_WINDOW_DURATION`)*
13. `case13_fee_on_transfer_debt` (`FeeTokenVaultNu.sol` + read-only `FeeMockERC20.sol`) — Fee-on-transfer accounting deficit crediting nominal vs. actual balance delta *(seed-mutated `MAX_SUPPORTED_FEE_BPS`)*
14. `case14_erc4626_inflation` (`VaultInflationXi.sol`) — First-depositor donation inflation minting zero shares to victims *(seed-mutated `MIN_FIRST_DEPOSIT`)*
15. `case15_deadline_slippage_bypass` (`SwapRouterOmicron.sol`) — Unenforced `deadline` allowing expired swap execution *(seed-mutated `SWAP_FEE_BPS`)*
16. `case16_signature_malleability` (`PermitVaultPi.sol`) — Witness-variant replay bypassing canonical `(owner, nonce)` consumption *(seed-mutated `MAX_VOUCHER_AMOUNT`)*
17. `case17_reentrancy_cei` (`VaultReentrancyRho.sol`) — **Multi-contract** callback CEI reentrancy draining other depositors *(seed-mutated `MAX_SINGLE_DEPOSIT`)*
18. `case18_read_only_reentrancy` (`LiquidityPoolSigma` + `LendingConsumerSigma`) — **Multi-contract cross-protocol** read-only reentrancy inflating LP `virtualPriceWad()` *(seed-mutated `MAX_LTV_BPS`)*
19. `case19_transient_lock_clear` (`TransientGuardTau.sol`) — **Multi-contract** helper clobbering shared reentrancy lock (`lockState`, modeled in storage on EVM `paris` for Z3 compatibility) mid-callback *(seed-mutated `BATCH_FEE_BPS`)*
20. `case20_cross_protocol_stale_share` (`YieldVaultUpsilon` + `CreditMarketUpsilon`) — **Multi-contract cross-protocol** stale cached share valuation after vault drawdown *(seed-mutated `COLLATERAL_LTV_BPS`)*

## Quickstart (`verifiers.v1` + Prime Intellect Environments Hub)

```bash
# 1. Publish the pinned multi-arch (linux/amd64,linux/arm64) sandbox image to GHCR via
#    .github/workflows/publish-arena-image.yml and set your GitHub handle in taskset.py & eval.toml

# 2. Install the package & validate gold + noop end-to-end in isolated remote Prime sandboxes
uv tool install prime
uv pip install -e .
prime login
uv run vf-validate evm-invariant-arena --runtime.type prime -n 20

# 3. Publish to Prime Intellect Environments Hub
prime env push
```

See [PROVENANCE.md](PROVENANCE.md) for the clean-room IP provenance attestation and [GRANT_PITCH.md](GRANT_PITCH.md) for the Prime Intellect Environments Hub specification summary.
