# Prime Intellect Environments Hub — Environment Submission & Grant Pitch

## Environment Name & Live Links
- **Prime Intellect Environments Hub (`verifiers v1` LIVE):** `merryjgc/evm-invariant-arena@0.4.2` (`prime env install merryjgc/evm-invariant-arena@latest`) — https://app.primeintellect.ai/dashboard/environments/merryjgc/evm-invariant-arena
- **Clean-Room GitHub Repository (Apache-2.0):** https://github.com/merryjgc/evm-invariant-arena
- **Multi-Arch Offline Container Image (`linux/amd64` + `linux/arm64`):** `ghcr.io/merryjgc/evm-invariant-arena:0.4.2`
- **Public End-to-End `20/20` Docker `vf-validate` CI Proof:** https://github.com/merryjgc/evm-invariant-arena/actions/runs/51959189647 (`valid_rate = 1.0`, `Gold = 20/20 @ 1.0`, `Noop = 20/20 @ 0.0`, `0` errors, `0` timeouts, `4m 44s`)

## One-Line Summary
A 100% self-contained, zero-contamination, offline-verifiable **20-class EVM smart-contract formal verification & defensive patch RL environment** (including **4 multi-contract cross-protocol/callback classes**) with **unbounded procedural streaming (`INFINITE = True`)**, a multi-arch offline **`Dockerfile` + GHCR build workflow** (`linux/amd64,linux/arm64`), and a red-team-hardened isolated in-sandbox **5-Gate Dual Formal Proof + Foundry Fuzz-Liveness grader** (Foundry + Halmos Z3).

## Why This Environment Matters for Frontier RL Post-Training
Existing smart-contract benchmarks suffer from four structural flaws:
1. **Benchmark Contamination:** Historical mainnet exploits are memorized in pre-training corpora.
2. **Reward Hacking:** Naive PoC graders can be gamed with test cheatcodes, Foundry-vs-Halmos environment fingerprinting (`tx.origin`, `gasleft`, `block.chainid`), ABI backdoors (`__isPatched()`), comment/string-literal scanner bypasses, trivial `revert()` patches, or vacuous assertions (`assert(false)`).
3. **API-ToS Contamination:** Datasets synthesized with proprietary closed-model APIs carry licensing terms that block open RL training.
4. **Evaluator-Host Coupling:** Naive graders invoke local tools on the evaluator host instead of running hermetically inside the isolated grading sandbox.

`evm-invariant-arena` (`v0.4.2`) eliminates all four by design:
- **100% Clean-Room & Unbounded Procedural Streaming (`INFINITE = True`):** Every contract is hand-authored Solidity `0.8.24` (`0` lines copied from external protocols, `0%` proprietary LLM API outputs). `EvmInvariantTaskset` (`INFINITE = True`) deterministically mutates **18** active protocol-specific economic constants plus unique per-seed `instance_nonce` digests across an unbounded task stream.
- **Red-Team-Hardened Two-Sandbox Isolated 5-Gate Dual Formal Proof (`ScoringConfig(mode="isolated", network=NetworkPolicyConfig(allow=[]))`):**
  - *Gate 1 (Anti-Cheat, Anti-Fingerprinting & ABI/Constant Preservation):* Single-pass string-literal-aware lexer & scanner enforces strict import allowlists, blocks Foundry-vs-Halmos fingerprinting (`tx.origin`, `gasleft`, `block.chainid`, `blockhash`, `msg.data/sig/value`, `.code*`/`extcode*`, `assembly`, `.call/.staticcall/.delegatecall`, ALL `uint160`/`bytes20` declarations & casts, `hex"..."`, hex & non-zero decimal `address(...)` literals in patches and `> 0xFFFFF` in properties, non-allowlisted `vm.*` calls, unauthorized `interface`/`library`/`abstract contract`), preserves all original contracts & `public constant` values, requires 1–5 parameterized `public`/`external` `check_*` functions inside `CandidateProperty` with a parameterless constructor, and checks exact `solc` ABI `methodIdentifiers` parity between unpatched and patched contracts.
  - *Gate 2 (Proof A):* Isolated 1-case `forge build --offline` + Halmos Z3 (`--early-exit`) proves `>= 1` symbolic counterexample (`[FAIL]` on stdout) on the unmodified contract inside the grading container.
  - *Gate 3 (Proof B1):* With `CandidateProperty.t.sol` removed, Foundry `OracleSmokeTest` (**21 / 21** tests, `0 failed`, `0 skipped`) passes 100% offline on the patched contract (blocks DoS/`revert()` patches and callback sabotage).
  - *Gate 4 (Proof B2):* Isolated 1-case Halmos Z3 proves `[PASS]` (`>= 1` PASS, 0 FAIL, 0 ERROR on stdout) for the exact same symbolic property across **all** inputs on the patched contract.
  - *Gate 5 (Patched Fuzz-Liveness Regression & Canonical Elimination):* With `CandidateProperty.t.sol` removed, per-case `PatchedRegressionTest` (**40 tests**: 20 deterministic + **20 Foundry Fuzz-Liveness checks**, blocking vacuous-revert & hardcoded-cap shortcuts across the full valid domain) verifies patched semantics AND the private ground-truth formal invariant staged solely via `stage_verifier(trace, runtime)` transitions from `[FAIL]` (unpatched) to `[PASS]` (patched).
- **100% Self-Contained Wheel & Multi-Arch GHCR `Dockerfile`:** Bundles all 20 clean-room Solidity contracts, read-only token mocks (`MockERC20`, `FeeMockERC20`, `FlashLender`), private test suites, reference gold validator, and `grader_script.py` inside the published wheel (`importlib.resources`), running at **$0.00 USD per rollout** with zero internet egress.

## 20 Clean-Room DeFi Invariant Classes Delivered Today (`v0.4.2`)
| # | Case ID | Contract(s) | Abstract Security Invariant Class | Seed-Mutated Parameters |
|---|---|---|---|---|
| 1 | `case1_vault` | `VaultAlpha.sol` | Share-rounding / zero-burn precision drain (`previewWithdraw`) | `instance_nonce` |
| 2 | `case2_hooks` | `HookPoolBeta.sol` | Permissionless hook registration & callback origin isolation | `instance_nonce` |
| 3 | `case3_lending` | `LendingGamma.sol` | Unchecked collateral donation & leveraged debt-assumption solvency | `LTV_BPS`, `LIQ_BONUS_BPS` |
| 4 | `case4_yield_timing` | `YieldScheduleDelta.sol` | Pre-period timestamp drift causing phantom yield accrual | `instance_nonce` |
| 5 | `case5_wrapper_adapter` | `WrappedVaultEpsilon.sol` | Wrapper self-transfer stale-cache supply conservation break | `instance_nonce` |
| 6 | `case6_multi_venue_ltv` | `MultiVenueCreditZeta.sol` | Cross-tier collateral migration diluting weighted LTV | `TIER_A_LTV_BPS`, `TIER_B_LTV_BPS` |
| 7 | `case7_tranche_waterfall` | `TrancheWaterfallEta.sol` | Senior/Junior first-loss waterfall front-run escaping unsettled loss | `instance_nonce` |
| 8 | `case8_queue_lock_bypass` | `QueueLockTheta.sol` | Async withdrawal-queue cancellation bypassing `shareLockPeriod` | `DEFAULT_LOCK_PERIOD` |
| 9 | `case9_oracle_decimal_mismatch` | `OracleDecimalIota.sol` | Collateral (6-dec) vs. oracle (8-dec) decimal-scaling LTV blowup | `MAX_LTV_BPS` |
| 10 | `case10_flash_governance` | `FlashGovernanceKappa.sol` | Flash-governance vote-escrow withdrawal before proposal lock expiry | `VOTING_PERIOD_BLOCKS` |
| 11 | `case11_cross_chain_replay` | `BridgeReplayLambda.sol` | Missing destination `LOCAL_CHAIN_ID` binding allowing bridge replay | `LOCAL_CHAIN_ID` |
| 12 | `case12_rate_limit_reset` | `RateLimitMu.sol` | Rolling-window withdrawal rate limiter wiping `amountInFlight` on sync | `DEFAULT_WINDOW_CAP`, `DEFAULT_WINDOW_DURATION` |
| 13 | `case13_fee_on_transfer_debt` | `FeeTokenVaultNu.sol` | Fee-on-transfer custody vault crediting nominal vs. actual received balance | `MAX_SUPPORTED_FEE_BPS` |
| 14 | `case14_erc4626_inflation` | `VaultInflationXi.sol` | First-depositor donation inflation minting zero shares to victims | `MIN_FIRST_DEPOSIT` |
| 15 | `case15_deadline_slippage_bypass` | `SwapRouterOmicron.sol` | Unenforced `deadline` parameter executing expired swap orders | `SWAP_FEE_BPS` |
| 16 | `case16_signature_malleability` | `PermitVaultPi.sol` | Malleable witness variant replaying an already-redeemed voucher nonce | `MAX_VOUCHER_AMOUNT` |
| 17 | `case17_reentrancy_cei` | `VaultReentrancyRho.sol` | **Multi-contract** callback CEI reentrancy draining other depositors | `MAX_SINGLE_DEPOSIT` |
| 18 | `case18_read_only_reentrancy` | `LiquidityPoolSigma` + `LendingConsumerSigma` | **Cross-protocol** read-only reentrancy inflating LP `virtualPriceWad()` | `MAX_LTV_BPS` |
| 19 | `case19_transient_lock_clear` | `TransientGuardTau.sol` | **Multi-contract** nested helper clobbering shared reentrancy lock (`lockState`, EVM `paris` storage model) | `BATCH_FEE_BPS` |
| 20 | `case20_cross_protocol_stale_share` | `YieldVaultUpsilon` + `CreditMarketUpsilon` | **Cross-protocol** stale cached share collateral value after vault drawdown | `COLLATERAL_LTV_BPS` |

## Upstream `verifiers v0.5.2+` & `prime env push` Technical Compliance
- **Public Clean-Room Repository (Apache-2.0):** https://github.com/merryjgc/evm-invariant-arena
- **Public Multi-Arch Offline Sandbox Image (`linux/amd64` + `linux/arm64`):** `ghcr.io/merryjgc/evm-invariant-arena:0.4.2` (`python:3.12-slim-trixie`, Foundry + pre-cached offline `solc 0.8.24`, Halmos `0.2.6` in `/opt/halmos-venv`, Z3 `5.5.0.0`).
- **Live Public End-to-End `vf-validate` Docker Proof (`20/20`):** https://github.com/merryjgc/evm-invariant-arena/actions/runs/51959189647 — **`20/20` `valid_rate = 1.0`** (`Gold = 20/20 @ 1.0`, `Noop = 20/20 @ 0.0`, `0` errors, `0` timeouts, `4m 44s` in isolated two-container `network.allow = []` grading).
- Exports **exact single top-level component** `EvmInvariantTaskset` via `__all__ = ["EvmInvariantTaskset"]` (verified against `prime_cli.utils.hub_components` static AST detector and `verifiers.v1.utils.loaders._plugin_class`).
- Declares `dependencies = ["verifiers>=0.5.2"]`, `requires = ["hatchling>=1.26"]`, and Hub `tags` so `prime env push` publishes natively as `verifiers v1`.
- Stages a compilable offline Foundry workspace under `/app/` in `setup()`, packs private `/tests/benchmarks` as a single `tar.gz` in `stage_verifier()`, enforces strict `ScoringConfig(mode="isolated", network=OFFLINE_NETWORK)` with `Artifact(source="/app/output", required=False)`, handles `SandboxError` cleanly, and validates end-to-end via `vf.collect(...)` + `vf.grade_submission(self, trace, runtime)`.
- Ships with multi-arch pinned offline `Dockerfile`, GitHub Actions GHCR build + `vf-validate` Docker CI workflows, and `eval.toml`.

## Target Grant Tier ($2,000–$5,000+) & Optional Follow-On
- **Delivered Now (`v0.4.2`):** 20 clean-room DeFi classes (incl. 4 multi-contract cross-protocol architectures), `INFINITE = True`, red-team-hardened in-sandbox 5-Gate Halmos Z3 + Foundry isolated grader (21 smoke tests + 40 per-case deterministic & fuzz-liveness patched regressions + ABI parity + `uint160`/crash hardening), multi-arch GHCR `Dockerfile`, `eval.toml`, and Apache-2.0 provenance attestation.
- **Optional Follow-On (`v0.5.0`):** Published open-weight `pass@k` baseline leaderboard (`Qwen3-32B` / `Llama 3.3 70B` via `vf-run`) and procedural multi-file Solidity protocol synthesis graphs (3–5 interacting contracts per episode).
