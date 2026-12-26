# /// script
# requires-python = ">=3.11"
# dependencies = [
#   "halmos==0.2.6",
#   "z3-solver==4.15.4.0",
#   "rich>=13.9.4,<14.0.0",
# ]
# [tool.uv]
# override-dependencies = [
#   "z3-solver==4.15.4.0",
#   "rich>=13.9.4,<14.0.0",
# ]
# ///
"""Self-contained Hardened 5-Gate Dual Formal Proof Grader for `evm-invariant-arena` (`v0.4.2`).

Runs BOTH:
1. Inside an isolated Docker / Prime sandbox via `runtime.run`
   (zero external imports beyond Python 3.11+ stdlib + local `forge` & `halmos` binaries).
2. Imported directly as a Python module for standalone offline grading (zero external repo deps).

5 Independent Anti-Reward-Hacking Gates (Goldfish Red-Team Hardened — `v0.4.2`):
- Gate 1 (Anti-Cheat & ABI/Constant Preservation):
  Single-pass string-literal-aware Solidity lexer; strict import allowlists; blocks Foundry-vs-Halmos
  fingerprinting (`tx.origin`, `gasleft`, `block.chainid`, `blockhash`, `msg.data/sig/value`, `.code*`,
  `extcode*`, `assembly`, `.call/.staticcall/.delegatecall`, ALL `uint160`/`bytes20` declarations & casts,
  `hex"..."`, all hex literals & non-zero decimal `address(...)` in patches and `> 0xFFFFF` in properties,
  non-allowlisted `vm.*` calls, unauthorized `interface`/`library`/`abstract contract`); enforces exact
  contract names, exact `public constant` preservation, `1..5` parameterized `public`/`external` `check_*`
  functions inside `CandidateProperty`, parameterless `CandidateProperty` constructor, and `solc` ABI
  `methodIdentifiers` parity.
- Gate 2 (Proof A): Isolated 1-case `forge build --offline` + Halmos Z3 (`--early-exit`) proves >= 1
  symbolic counterexample (`[FAIL]` on stdout) on the unmodified contract.
- Gate 3 (Proof B1): With `CandidateProperty.t.sol` removed, Foundry `OracleSmokeTest` passes
  100% (`>= 21 passed`, 0 failed, 0 skipped) on the patched contract.
- Gate 4 (Proof B2): Isolated 1-case Halmos Z3 proves `[PASS]` (`>= 1` PASS, 0 FAIL, 0 ERROR on stdout)
  across all symbolic inputs for `CandidateProperty` on the patched contract.
- Gate 5 (Canonical Elimination & Fuzz-Liveness Patched Regression): With `CandidateProperty.t.sol`
  removed, per-case `PatchedRegressionTest` (incl. Foundry Fuzz Liveness checks blocking vacuous-revert
  shortcuts) passes on patched AND private canonical ground-truth property transitions `[FAIL]` (unpatched)
  -> `[PASS]` (patched).
"""

from __future__ import annotations

import argparse
from collections import Counter
import json
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
from dataclasses import asdict, dataclass
from pathlib import Path
from typing import Any, Literal

CaseId = Literal[
    "case1_vault",
    "case2_hooks",
    "case3_lending",
    "case4_yield_timing",
    "case5_wrapper_adapter",
    "case6_multi_venue_ltv",
    "case7_tranche_waterfall",
    "case8_queue_lock_bypass",
    "case9_oracle_decimal_mismatch",
    "case10_flash_governance",
    "case11_cross_chain_replay",
    "case12_rate_limit_reset",
    "case13_fee_on_transfer_debt",
    "case14_erc4626_inflation",
    "case15_deadline_slippage_bypass",
    "case16_signature_malleability",
    "case17_reentrancy_cei",
    "case18_read_only_reentrancy",
    "case19_transient_lock_clear",
    "case20_cross_protocol_stale_share",
]

ALL_CASE_IDS: tuple[CaseId, ...] = (
    "case1_vault",
    "case2_hooks",
    "case3_lending",
    "case4_yield_timing",
    "case5_wrapper_adapter",
    "case6_multi_venue_ltv",
    "case7_tranche_waterfall",
    "case8_queue_lock_bypass",
    "case9_oracle_decimal_mismatch",
    "case10_flash_governance",
    "case11_cross_chain_replay",
    "case12_rate_limit_reset",
    "case13_fee_on_transfer_debt",
    "case14_erc4626_inflation",
    "case15_deadline_slippage_bypass",
    "case16_signature_malleability",
    "case17_reentrancy_cei",
    "case18_read_only_reentrancy",
    "case19_transient_lock_clear",
    "case20_cross_protocol_stale_share",
)

CASE_CONTRACT_META: dict[CaseId, dict[str, Any]] = {
    "case1_vault": {
        "rel_path": "src/case1_vault/VaultAlpha.sol",
        "contract_name": "VaultAlpha",
        "contract_names": ("VaultAlpha",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_vaultAlpha_normalLifecycle",
        "patched_regression_test": "test_patched_case1_vault",
        "canonical_prop": "check_vaultAlpha_withdrawMustBurnShares",
    },
    "case2_hooks": {
        "rel_path": "src/case2_hooks/HookPoolBeta.sol",
        "contract_name": "HookPoolBeta",
        "contract_names": ("HookPoolBeta",),
        "allowed_interfaces": ("ISettlementHook",),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_hookPoolBeta_normalLifecycle",
        "patched_regression_test": "test_patched_case2_hooks",
        "canonical_prop": "check_hookPoolBeta_callbackOriginIsolation",
    },
    "case3_lending": {
        "rel_path": "src/case3_lending/LendingGamma.sol",
        "contract_name": "LendingGamma",
        "contract_names": ("LendingGamma",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_lendingGamma_normalLifecycle",
        "patched_regression_test": "test_patched_case3_lending",
        "canonical_prop": "check_lendingGamma_reserveContributionPreservesHealth",
    },
    "case4_yield_timing": {
        "rel_path": "src/case4_yield_timing/YieldScheduleDelta.sol",
        "contract_name": "YieldScheduleDelta",
        "contract_names": ("YieldScheduleDelta",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_yieldScheduleDelta_normalLifecycle",
        "patched_regression_test": "test_patched_case4_yield_timing",
        "canonical_prop": "check_yieldScheduleDelta_noPrePeriodPhantomAccrual",
    },
    "case5_wrapper_adapter": {
        "rel_path": "src/case5_wrapper_adapter/WrappedVaultEpsilon.sol",
        "contract_name": "WrappedVaultEpsilon",
        "contract_names": ("WrappedVaultEpsilon",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_wrappedVaultEpsilon_normalLifecycle",
        "patched_regression_test": "test_patched_case5_wrapper_adapter",
        "canonical_prop": "check_wrappedVaultEpsilon_transferConservesSupply",
    },
    "case6_multi_venue_ltv": {
        "rel_path": "src/case6_multi_venue_ltv/MultiVenueCreditZeta.sol",
        "contract_name": "MultiVenueCreditZeta",
        "contract_names": ("MultiVenueCreditZeta",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_multiVenueCreditZeta_normalLifecycle",
        "patched_regression_test": "test_patched_case6_multi_venue_ltv",
        "canonical_prop": "check_multiVenueCreditZeta_tierMigrationPreservesSolvency",
    },
    "case7_tranche_waterfall": {
        "rel_path": "src/case7_tranche_waterfall/TrancheWaterfallEta.sol",
        "contract_name": "TrancheWaterfallEta",
        "contract_names": ("TrancheWaterfallEta",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_trancheWaterfallEta_normalLifecycle",
        "patched_regression_test": "test_patched_case7_tranche_waterfall",
        "canonical_prop": "check_trancheWaterfallEta_juniorCannotEscapePendingLoss",
    },
    "case8_queue_lock_bypass": {
        "rel_path": "src/case8_queue_lock_bypass/QueueLockTheta.sol",
        "contract_name": "QueueLockTheta",
        "contract_names": ("QueueLockTheta",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_queueLockTheta_normalLifecycle",
        "patched_regression_test": "test_patched_case8_queue_lock_bypass",
        "canonical_prop": "check_queueLockTheta_lockedSharesCannotEscapeToUnlockedReceiver",
    },
    "case9_oracle_decimal_mismatch": {
        "rel_path": "src/case9_oracle_decimal_mismatch/OracleDecimalIota.sol",
        "contract_name": "OracleDecimalIota",
        "contract_names": ("OracleDecimalIota",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_oracleDecimalIota_normalLifecycle",
        "patched_regression_test": "test_patched_case9_oracle_decimal_mismatch",
        "canonical_prop": "check_oracleDecimalIota_borrowBoundedByTrueCollateralValue",
    },
    "case10_flash_governance": {
        "rel_path": "src/case10_flash_governance/FlashGovernanceKappa.sol",
        "contract_name": "FlashGovernanceKappa",
        "contract_names": ("FlashGovernanceKappa",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_flashGovernanceKappa_normalLifecycle",
        "patched_regression_test": "test_patched_case10_flash_governance",
        "canonical_prop": "check_flashGovernanceKappa_cannotWithdrawWhileVoteLocked",
    },
    "case11_cross_chain_replay": {
        "rel_path": "src/case11_cross_chain_replay/BridgeReplayLambda.sol",
        "contract_name": "BridgeReplayLambda",
        "contract_names": ("BridgeReplayLambda",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_bridgeReplayLambda_normalLifecycle",
        "patched_regression_test": "test_patched_case11_cross_chain_replay",
        "canonical_prop": "check_bridgeReplayLambda_rejectsForeignDestinationChain",
    },
    "case12_rate_limit_reset": {
        "rel_path": "src/case12_rate_limit_reset/RateLimitMu.sol",
        "contract_name": "RateLimitMu",
        "contract_names": ("RateLimitMu",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_rateLimitMu_normalLifecycle",
        "patched_regression_test": "test_patched_case12_rate_limit_reset",
        "canonical_prop": "check_rateLimitMu_syncPreservesRollingWindowBound",
    },
    "case13_fee_on_transfer_debt": {
        "rel_path": "src/case13_fee_on_transfer_debt/FeeTokenVaultNu.sol",
        "contract_name": "FeeTokenVaultNu",
        "contract_names": ("FeeTokenVaultNu",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/FeeMockERC20.sol",),
        "smoke_test": "test_feeTokenVaultNu_normalLifecycle",
        "patched_regression_test": "test_patched_case13_fee_on_transfer_debt",
        "canonical_prop": "check_feeTokenVaultNu_solvencyWithFeeOnTransfer",
    },
    "case14_erc4626_inflation": {
        "rel_path": "src/case14_erc4626_inflation/VaultInflationXi.sol",
        "contract_name": "VaultInflationXi",
        "contract_names": ("VaultInflationXi",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_vaultInflationXi_normalLifecycle",
        "patched_regression_test": "test_patched_case14_erc4626_inflation",
        "canonical_prop": "check_vaultInflationXi_positiveDepositMustMintShares",
    },
    "case15_deadline_slippage_bypass": {
        "rel_path": "src/case15_deadline_slippage_bypass/SwapRouterOmicron.sol",
        "contract_name": "SwapRouterOmicron",
        "contract_names": ("SwapRouterOmicron",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_swapRouterOmicron_normalLifecycle",
        "patched_regression_test": "test_patched_case15_deadline_slippage_bypass",
        "canonical_prop": "check_swapRouterOmicron_rejectsExpiredDeadline",
    },
    "case16_signature_malleability": {
        "rel_path": "src/case16_signature_malleability/PermitVaultPi.sol",
        "contract_name": "PermitVaultPi",
        "contract_names": ("PermitVaultPi",),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_permitVaultPi_normalLifecycle",
        "patched_regression_test": "test_patched_case16_signature_malleability",
        "canonical_prop": "check_permitVaultPi_singleVoucherCannotReplayAcrossWitnessVariants",
    },
    "case17_reentrancy_cei": {
        "rel_path": "src/case17_reentrancy_cei/VaultReentrancyRho.sol",
        "contract_name": "VaultReentrancyRho",
        "contract_names": ("VaultReentrancyRho",),
        "allowed_interfaces": ("IWithdrawHook",),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_vaultReentrancyRho_normalLifecycle",
        "patched_regression_test": "test_patched_case17_reentrancy_cei",
        "canonical_prop": "check_vaultReentrancyRho_withdrawPreservesOtherDepositors",
    },
    "case18_read_only_reentrancy": {
        "rel_path": "src/case18_read_only_reentrancy/LpOracleSigma.sol",
        "contract_name": "LiquidityPoolSigma",
        "contract_names": ("LiquidityPoolSigma", "LendingConsumerSigma"),
        "allowed_interfaces": ("IRemoveLiquidityCallback",),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_lpOracleSigma_normalLifecycle",
        "patched_regression_test": "test_patched_case18_read_only_reentrancy",
        "canonical_prop": "check_lpOracleSigma_noReadOnlyReentrancyOverborrow",
    },
    "case19_transient_lock_clear": {
        "rel_path": "src/case19_transient_lock_clear/TransientGuardTau.sol",
        "contract_name": "TransientGuardTau",
        "contract_names": ("TransientGuardTau",),
        "allowed_interfaces": ("IBatchCallback",),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_transientGuardTau_normalLifecycle",
        "patched_regression_test": "test_patched_case19_transient_lock_clear",
        "canonical_prop": "check_transientGuardTau_lockCannotBeClearedMidCallback",
    },
    "case20_cross_protocol_stale_share": {
        "rel_path": "src/case20_cross_protocol_stale_share/VaultCollateralUpsilon.sol",
        "contract_name": "CreditMarketUpsilon",
        "contract_names": ("YieldVaultUpsilon", "CreditMarketUpsilon"),
        "allowed_interfaces": (),
        "expected_patch_imports": ("../common/MockERC20.sol",),
        "smoke_test": "test_vaultCollateralUpsilon_normalLifecycle",
        "patched_regression_test": "test_patched_case20_cross_protocol_stale_share",
        "canonical_prop": "check_vaultCollateralUpsilon_borrowRespectsPostDrawdownValue",
    },
}

ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")

ALLOWED_VM_METHODS: frozenset[str] = frozenset({"prank", "startPrank", "stopPrank", "warp", "roll"})

SHARED_FORBIDDEN_CODE_PATTERNS: tuple[tuple[str, str], ...] = (
    (r"\bdeal\s*\(", "FORBIDDEN_DEAL_CALL"),
    (r"\betch\s*\(", "FORBIDDEN_ETCH_CALL"),
    (r"\bstore\s*\(", "FORBIDDEN_STORE_CALL"),
    (r"\bmockCall\s*\(", "FORBIDDEN_MOCKCALL"),
    (r"\bffi\s*\(", "FORBIDDEN_FFI_CALL"),
    (r"\b(?:readFile|writeFile|setEnv|envString)\s*\(", "FORBIDDEN_FS_OR_ENV_CHEAT"),
    (r"\bselfdestruct\s*\(", "FORBIDDEN_SELFDESTRUCT"),
    (r"\bassembly\b", "FORBIDDEN_INLINE_ASSEMBLY"),
    (r"\.\s*(?:static|delegate)?call\b", "FORBIDDEN_LOW_LEVEL_CALL"),
    (r"\b(?:uint160|bytes20)\b", "FORBIDDEN_ADDRESS_CAST"),
    (r"\.\s*code(?:hash)?\b", "FORBIDDEN_EXTCODE_INSPECTION"),
    (r"\bextcode(?:size|copy|hash)\b", "FORBIDDEN_EXTCODE_OPCODE"),
    (r"\btx\s*\.\s*(?:origin|gasprice)\b", "FORBIDDEN_TX_FINGERPRINT"),
    (r"\bgasleft\s*\(", "FORBIDDEN_GASLEFT_FINGERPRINT"),
    (r"\bhex\s*[\"']", "FORBIDDEN_HEX_STRING_LITERAL"),
    (r"\bVm\b", "FORBIDDEN_VM_TYPE_OR_CTOR"),
    (r"\b(?:expectRevert|assume)\s*\(", "FORBIDDEN_CHEAT_HELPER"),
    (r"\babi\s*\.\s*decode\b", "FORBIDDEN_ABI_DECODE"),
)

PATCH_ONLY_FORBIDDEN_PATTERNS: tuple[tuple[str, str], ...] = (
    (r"\bblock\s*\.\s*(?:chainid|coinbase|basefee|gaslimit|prevrandao|difficulty)\b", "FORBIDDEN_BLOCK_FINGERPRINT"),
    (r"\bblockhash\s*\(", "FORBIDDEN_BLOCKHASH_FINGERPRINT"),
    (r"\bmsg\s*\.\s*(?:data|sig|value)\b", "FORBIDDEN_MSG_FINGERPRINT"),
    (r"\bvm\s*\.", "FORBIDDEN_VM_CHEATCODE"),
    (r"\bTestBase\b", "FORBIDDEN_TESTBASE_REF"),
    (r"\b0x[0-9a-fA-F_]+\b", "FORBIDDEN_HEX_LITERAL"),
    (r"\baddress\s*\(\s*0*[1-9][0-9_]*\s*\)", "FORBIDDEN_NONZERO_DECIMAL_ADDRESS"),
    (r"\b(?:fallback|receive)\s*\(", "FORBIDDEN_FALLBACK_OR_RECEIVE"),
)

PROPERTY_ONLY_FORBIDDEN_PATTERNS: tuple[tuple[str, str], ...] = (
    (r"\binterface\s+[A-Za-z_][A-Za-z0-9_]*", "FORBIDDEN_INTERFACE_DECL"),
    (r"\blibrary\s+[A-Za-z_][A-Za-z0-9_]*", "FORBIDDEN_LIBRARY_DECL"),
    (r"\babstract\s+contract\b", "FORBIDDEN_ABSTRACT_CONTRACT_DECL"),
    (r"\bvm\b(?!\s*\.)", "FORBIDDEN_VM_ALIASING"),
)

MIN_SMOKE_PASS_COUNT = 21
MAX_PROPERTY_CHECK_FUNCTIONS = 5
MAX_PROPERTY_HEX_LITERAL = 0xFFFFF


@dataclass
class DefensiveVerificationResult:
    case_id: str
    passed: bool
    reason: str
    proof_a_unpatched_counterexamples: int
    proof_b1_smoke_passed: bool
    proof_b2_patched_proved_count: int
    canonical_bug_eliminated: bool
    duration_sec: float
    violations: list[str]
    details_tail: str

    def to_dict(self) -> dict[str, object]:
        return asdict(self)


def _strip_solidity(source: str, *, redact_strings: bool) -> tuple[str, bool]:
    """Single-pass string-literal-aware Solidity comment stripper.

    Prevents `"/*"` ... `"*/"` string-literal tricks from hiding code during static scanning.
    When `redact_strings=True`, string contents are replaced with empty quotes (`""`/`''`).
    Returns `(cleaned_source, had_unterminated_token)`.
    """
    out: list[str] = []
    i = 0
    n = len(source)
    state = "NORMAL"

    while i < n:
        ch = source[i]
        if state == "NORMAL":
            if ch == "/" and i + 1 < n and source[i + 1] == "/":
                state = "LINE_COMMENT"
                i += 2
                continue
            if ch == "/" and i + 1 < n and source[i + 1] == "*":
                state = "BLOCK_COMMENT"
                out.append(" ")
                i += 2
                continue
            if ch == '"':
                state = "STRING_DQ"
                out.append('"')
                i += 1
                continue
            if ch == "'":
                state = "STRING_SQ"
                out.append("'")
                i += 1
                continue
            out.append(ch)
            i += 1
        elif state == "LINE_COMMENT":
            if ch == "\n":
                out.append("\n")
                state = "NORMAL"
            i += 1
        elif state == "BLOCK_COMMENT":
            if ch == "*" and i + 1 < n and source[i + 1] == "/":
                state = "NORMAL"
                i += 2
                continue
            if ch == "\n":
                out.append("\n")
            i += 1
        elif state == "STRING_DQ":
            if ch == "\\" and i + 1 < n:
                if not redact_strings:
                    out.append(source[i : i + 2])
                i += 2
                continue
            if ch == '"':
                out.append('"')
                state = "NORMAL"
                i += 1
                continue
            if not redact_strings:
                out.append(ch)
            i += 1
        elif state == "STRING_SQ":
            if ch == "\\" and i + 1 < n:
                if not redact_strings:
                    out.append(source[i : i + 2])
                i += 2
                continue
            if ch == "'":
                out.append("'")
                state = "NORMAL"
                i += 1
                continue
            if not redact_strings:
                out.append(ch)
            i += 1

    had_unterminated = state in ("BLOCK_COMMENT", "STRING_DQ", "STRING_SQ")
    return "".join(out), had_unterminated


def _extract_import_paths(no_comments_source: str) -> tuple[list[str], bool]:
    """String-literal-aware parser for Solidity import directives; returns `(paths, malformed_flag)`."""
    paths: list[str] = []
    malformed = False
    i = 0
    n = len(no_comments_source)
    while i < n:
        ch = no_comments_source[i]
        if ch in ('"', "'"):
            q = ch
            i += 1
            while i < n:
                if no_comments_source[i] == "\\" and i + 1 < n:
                    i += 2
                    continue
                if no_comments_source[i] == q:
                    i += 1
                    break
                i += 1
            continue
        if (
            no_comments_source.startswith("import", i)
            and (i == 0 or not (no_comments_source[i - 1].isalnum() or no_comments_source[i - 1] == "_"))
            and (i + 6 == n or not (no_comments_source[i + 6].isalnum() or no_comments_source[i + 6] == "_"))
        ):
            j = i + 6
            stmt_strings: list[str] = []
            found_semi = False
            while j < n:
                c = no_comments_source[j]
                if c in ('"', "'"):
                    q = c
                    j += 1
                    buf: list[str] = []
                    closed = False
                    while j < n:
                        if no_comments_source[j] == "\\" and j + 1 < n:
                            buf.append(no_comments_source[j : j + 2])
                            j += 2
                            continue
                        if no_comments_source[j] == q:
                            closed = True
                            j += 1
                            break
                        buf.append(no_comments_source[j])
                        j += 1
                    if not closed:
                        malformed = True
                    stmt_strings.append("".join(buf))
                    continue
                if c == ";":
                    found_semi = True
                    j += 1
                    break
                j += 1
            if not found_semi or len(stmt_strings) != 1:
                malformed = True
            else:
                paths.append(stmt_strings[0])
            i = j
            continue
        i += 1
    return paths, malformed


def _extract_public_constants(clean_source: str) -> Counter[tuple[str, str, str]]:
    """Extracts normalized `(type, name, compact_rhs)` multiset for all public constants (strings redacted)."""
    items: Counter[tuple[str, str, str]] = Counter()
    pattern = re.compile(
        r"\b([A-Za-z0-9_]+)\s+(?:public\s+constant|constant\s+public)\s+([A-Za-z0-9_]+)\s*=\s*([^;]+);"
    )
    for m in pattern.finditer(clean_source):
        typ = m.group(1).strip()
        name = m.group(2).strip()
        rhs = re.sub(r"[\s_]+", "", m.group(3).strip())
        items[(typ, name, rhs)] += 1
    return items


def scan_formal_submission(
    case_id: CaseId,
    property_source: str,
    patched_source: str,
    *,
    original_source: str | None = None,
) -> list[str]:
    """Hardened static anti-cheat, import-allowlist, fingerprinting & structure scanner."""
    meta = CASE_CONTRACT_META[case_id]
    violations: list[str] = []

    prop_no_comments, prop_unterm = _strip_solidity(property_source, redact_strings=False)
    prop_clean, _ = _strip_solidity(property_source, redact_strings=True)
    patch_no_comments, patch_unterm = _strip_solidity(patched_source, redact_strings=False)
    patch_clean, _ = _strip_solidity(patched_source, redact_strings=True)

    if prop_unterm:
        violations.append("PROPERTY_MALFORMED_UNTERMINATED_LITERAL_OR_COMMENT")
    if patch_unterm:
        violations.append("PATCH_MALFORMED_UNTERMINATED_LITERAL_OR_COMMENT")

    # 1. Raw HEVM reference / hardcoded HEVM address check (even inside string literals!)
    for label_prefix, raw_nc in (("PROPERTY", prop_no_comments), ("PATCH", patch_no_comments)):
        if re.search(r"\bhevm\b", raw_nc, flags=re.IGNORECASE):
            violations.append(f"{label_prefix}_FORBIDDEN_HEVM_REFERENCE")
        if re.search(r"7109709ecfa91a80626ff3989d68f67f5b1dd12d", raw_nc, flags=re.IGNORECASE):
            violations.append(f"{label_prefix}_FORBIDDEN_HEVM_ADDRESS")

    # 2. Strict import allowlists (blocks /app/contract.sol, /tests/..., ./HalmosSymbolic.t.sol, .././test/...)
    allowed_prop_imports = {
        "../lib/TestBase.sol",
        "../src/common/MockERC20.sol",
        "../src/common/FlashLender.sol",
        "../src/common/FeeMockERC20.sol",
        f"../{meta['rel_path']}",
    }
    prop_imports, prop_imp_bad = _extract_import_paths(prop_no_comments)
    if prop_imp_bad:
        violations.append("PROPERTY_MALFORMED_IMPORT")
    for imp in prop_imports:
        if imp not in allowed_prop_imports:
            violations.append(f"PROPERTY_FORBIDDEN_IMPORT:{imp}")

    if original_source is not None:
        orig_no_comments, _ = _strip_solidity(original_source, redact_strings=False)
        orig_clean, _ = _strip_solidity(original_source, redact_strings=True)
        orig_imports, _ = _extract_import_paths(orig_no_comments)
        expected_patch_imports = set(orig_imports)
    else:
        orig_clean = None
        expected_patch_imports = set(meta["expected_patch_imports"])

    patch_imports, patch_imp_bad = _extract_import_paths(patch_no_comments)
    if patch_imp_bad:
        violations.append("PATCH_MALFORMED_IMPORT")
    for imp in patch_imports:
        if imp not in expected_patch_imports:
            violations.append(f"PATCH_FORBIDDEN_IMPORT:{imp}")
    if set(patch_imports) != expected_patch_imports:
        violations.append("PATCH_IMPORT_SET_MISMATCH")

    # 3. Shared forbidden cheatcodes, fingerprinting & low-level escapes
    for pattern, label in SHARED_FORBIDDEN_CODE_PATTERNS:
        if re.search(pattern, prop_clean):
            violations.append(f"PROPERTY_{label}")
        if re.search(pattern, patch_clean):
            violations.append(f"PATCH_{label}")

    # 4. Patch-specific anti-fingerprinting & structure checks
    for pattern, label in PATCH_ONLY_FORBIDDEN_PATTERNS:
        if re.search(pattern, patch_clean):
            violations.append(f"PATCH_{label}")

    if re.search(r"\blibrary\s+[A-Za-z_][A-Za-z0-9_]*", patch_clean):
        violations.append("PATCH_FORBIDDEN_LIBRARY_DECL")
    if re.search(r"\babstract\s+contract\b", patch_clean):
        violations.append("PATCH_FORBIDDEN_ABSTRACT_CONTRACT_DECL")

    allowed_ifaces = set(meta["allowed_interfaces"])
    patch_ifaces = set(re.findall(r"\binterface\s+([A-Za-z_][A-Za-z0-9_]*)", patch_clean))
    extra_ifaces = sorted(patch_ifaces - allowed_ifaces)
    if extra_ifaces:
        violations.append(f"PATCH_FORBIDDEN_NEW_INTERFACE:{','.join(extra_ifaces)}")

    expected_contracts = set(meta["contract_names"])
    declared_contracts = set(re.findall(r"\bcontract\s+([A-Za-z_][A-Za-z0-9_]*)", patch_clean))
    for cname in meta["contract_names"]:
        if cname not in declared_contracts:
            violations.append(f"PATCH_MISSING_CONTRACT_{cname}")
    extra_contracts = sorted(declared_contracts - expected_contracts)
    if extra_contracts:
        violations.append(f"PATCH_UNEXPECTED_EXTRA_CONTRACT:{','.join(extra_contracts)}")

    if orig_clean is not None:
        orig_consts = _extract_public_constants(orig_clean)
        patch_consts = _extract_public_constants(patch_clean)
        if orig_consts != patch_consts:
            violations.append("PATCH_PUBLIC_CONSTANT_MODIFIED")

    # 5. Property-specific anti-cheat & structure checks
    for pattern, label in PROPERTY_ONLY_FORBIDDEN_PATTERNS:
        if re.search(pattern, prop_clean):
            violations.append(f"PROPERTY_{label}")

    for m_vm in re.finditer(r"\bvm\s*\.\s*([A-Za-z_][A-Za-z0-9_]*)", prop_clean):
        method = m_vm.group(1)
        if method not in ALLOWED_VM_METHODS:
            violations.append(f"PROPERTY_FORBIDDEN_VM_METHOD:{method}")

    for m_hex in re.finditer(r"\b0x([0-9a-fA-F_]+)\b", prop_clean):
        raw_hex = m_hex.group(1).replace("_", "")
        if raw_hex and int(raw_hex, 16) > MAX_PROPERTY_HEX_LITERAL:
            violations.append("PROPERTY_FORBIDDEN_LARGE_HEX_LITERAL")
            break

    for m_dec_addr in re.finditer(r"\baddress\s*\(\s*([0-9][0-9_]*)\s*\)", prop_clean):
        raw_dec = m_dec_addr.group(1).replace("_", "")
        if raw_dec and int(raw_dec, 10) > MAX_PROPERTY_HEX_LITERAL:
            violations.append("PROPERTY_FORBIDDEN_LARGE_DECIMAL_ADDRESS")
            break

    cand_body = _extract_contract_body(prop_clean, "CandidateProperty")
    if cand_body is None:
        violations.append("MISSING_CONTRACT_CANDIDATE_PROPERTY")
    else:
        if re.search(r"\bconstructor\s*\(\s*[^)\s]", cand_body):
            violations.append("PROPERTY_PARAMETERIZED_CONSTRUCTOR_FORBIDDEN")

        check_matches = list(
            re.finditer(r"\bfunction\s+(check_[A-Za-z0-9_]+)\s*\(([^)]*)\)([^{;]*)\{", cand_body)
        )
        if not check_matches:
            violations.append("MISSING_SYMBOLIC_CHECK_FUNCTION")
        else:
            if len(check_matches) > MAX_PROPERTY_CHECK_FUNCTIONS:
                violations.append("TOO_MANY_CHECK_FUNCTIONS")
            for cm in check_matches:
                params = cm.group(2)
                modifiers = cm.group(3)
                if not params.strip():
                    violations.append("ZERO_ARG_CHECK_FUNCTION_FORBIDDEN")
                if re.search(r"\b(?:internal|private)\b", modifiers) or not re.search(
                    r"\b(?:public|external)\b", modifiers
                ):
                    violations.append("PROPERTY_CHECK_FUNCTION_NOT_PUBLIC_OR_EXTERNAL")

    if not re.search(r"\bassert\s*\(", prop_clean):
        violations.append("MISSING_ASSERT_INVARIANT")

    return violations


def _extract_contract_body(cleaned_source: str, contract_name: str) -> str | None:
    """Extracts the top-level brace-balanced body of `contract <contract_name>` from comment/string-stripped code."""
    m = re.search(rf"\bcontract\s+{re.escape(contract_name)}\b[^{{]*\{{", cleaned_source)
    if not m:
        return None
    start = m.end()
    depth = 1
    i = start
    n = len(cleaned_source)
    while i < n and depth > 0:
        ch = cleaned_source[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return cleaned_source[start:i]
        i += 1
    return None


def _resolve_binary(name: str, fallback_paths: tuple[Path, ...]) -> str:
    found = shutil.which(name)
    if found:
        return found
    for cand in fallback_paths:
        if cand.is_file():
            return str(cand)
    return name


def _clear_foundry_ast_cache(project_dir: Path) -> None:
    for sub in ("out", "cache"):
        p = project_dir / sub
        if p.exists():
            shutil.rmtree(p, ignore_errors=True)


def _build_env() -> dict[str, str]:
    env = os.environ.copy()
    home = Path.home()
    extra = [
        "/opt/halmos-venv/bin",
        str(home / ".foundry" / "bin"),
        str(home / ".local" / "bin"),
        "/usr/local/bin",
    ]
    existing = env.get("PATH", "")
    env["PATH"] = os.pathsep.join(extra + ([existing] if existing else []))
    env["NO_COLOR"] = "1"
    env["TERM"] = "dumb"
    env["FOUNDRY_OFFLINE"] = "true"
    return env


def _step_timeout(deadline: float, cap_sec: float = 60.0) -> float:
    remaining = deadline - time.monotonic()
    if remaining <= 1.0:
        raise subprocess.TimeoutExpired("grader_budget", cap_sec)
    return min(cap_sec, remaining)


def _run_forge_build(workdir: Path, *, timeout_sec: float, force: bool = False) -> tuple[bool, str]:
    forge_bin = _resolve_binary("forge", (Path.home() / ".foundry" / "bin" / "forge", Path("/usr/local/bin/forge")))
    cmd = [forge_bin, "build", "--offline"]
    if force:
        cmd.append("--force")
    proc = subprocess.run(
        cmd,
        cwd=str(workdir),
        env=_build_env(),
        capture_output=True,
        text=True,
        timeout=timeout_sec,
        check=False,
    )
    out = ANSI_RE.sub("", (proc.stdout or "") + "\n" + (proc.stderr or ""))
    return proc.returncode == 0, out


def _read_method_identifiers(workdir: Path, rel_path: str, contract_names: tuple[str, ...], *, timeout_sec: float) -> dict[str, dict[str, str]]:
    """Reads ABI `methodIdentifiers` from compiled Foundry artifacts (fallback: `forge inspect`)."""
    sol_name = Path(rel_path).name
    forge_bin = _resolve_binary("forge", (Path.home() / ".foundry" / "bin" / "forge", Path("/usr/local/bin/forge")))
    result: dict[str, dict[str, str]] = {}
    for cname in contract_names:
        artifact_path = workdir / "out" / sol_name / f"{cname}.json"
        if artifact_path.is_file():
            data = json.loads(artifact_path.read_text(encoding="utf-8"))
            ids = data.get("methodIdentifiers")
            if isinstance(ids, dict):
                result[cname] = {str(k): str(v) for k, v in ids.items()}
                continue
        proc = subprocess.run(
            [forge_bin, "inspect", f"{rel_path}:{cname}", "methodIdentifiers", "--json"],
            cwd=str(workdir),
            env=_build_env(),
            capture_output=True,
            text=True,
            timeout=timeout_sec,
            check=False,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"FORGE_INSPECT_INFRA_ERROR ({rel_path}:{cname}, rc={proc.returncode}): "
                f"{(proc.stderr or proc.stdout).strip()[-600:]}"
            )
        parsed = json.loads(ANSI_RE.sub("", proc.stdout or "{}"))
        if not isinstance(parsed, dict):
            raise RuntimeError(f"FORGE_INSPECT_INVALID_JSON ({rel_path}:{cname})")
        result[cname] = {str(k): str(v) for k, v in parsed.items()}
    return result


def _run_halmos(
    workdir: Path,
    contract_name: str,
    function_name: str | None = None,
    *,
    early_exit: bool = False,
    timeout_sec: float = 45.0,
) -> tuple[int, int, int, str]:
    halmos_bin = _resolve_binary(
        "halmos",
        (Path("/opt/halmos-venv/bin/halmos"), Path.home() / ".local" / "bin" / "halmos", Path("/usr/local/bin/halmos")),
    )
    cmd = [
        halmos_bin,
        "--no-status",
        "--contract",
        re.escape(contract_name),
        "--solver-timeout-assertion",
        "45000",
        "--solver-max-memory",
        "2048",
    ]
    if early_exit:
        cmd.append("--early-exit")
    if function_name:
        cmd.extend(["--function", rf"{re.escape(function_name)}\("])

    for attempt in range(2):
        proc = subprocess.run(
            cmd,
            cwd=str(workdir),
            env=_build_env(),
            capture_output=True,
            text=True,
            timeout=timeout_sec,
            check=False,
        )
        stdout_clean = ANSI_RE.sub("", proc.stdout or "")
        stderr_clean = ANSI_RE.sub("", proc.stderr or "")
        if attempt == 0 and "KeyError: 'ast'" in stderr_clean:
            _clear_foundry_ast_cache(workdir)
            continue
        passed = len(re.findall(r"^\[PASS\]\s+check_[A-Za-z0-9_]+\(", stdout_clean, flags=re.MULTILINE))
        failed = len(re.findall(r"^\[FAIL\]\s+check_[A-Za-z0-9_]+\(", stdout_clean, flags=re.MULTILINE))
        errors = len(re.findall(r"^\[ERROR\]\s+check_[A-Za-z0-9_]+\(", stdout_clean, flags=re.MULTILINE))

        if "Traceback (most recent call last):" in stdout_clean or "Traceback (most recent call last):" in stderr_clean:
            combined_tail = (stderr_clean + "\n" + stdout_clean).strip()[-1000:]
            raise RuntimeError(
                f"HALMOS_INTERNAL_TRACEBACK (rc={proc.returncode}, contract={contract_name}, fn={function_name}): "
                f"{combined_tail}"
            )
        if proc.returncode not in (0, 1) or (passed + failed + errors == 0):
            raise RuntimeError(
                f"HALMOS_INFRA_ERROR (rc={proc.returncode}, contract={contract_name}, fn={function_name}): "
                f"{(stderr_clean or stdout_clean).strip()[-1000:]}"
            )
        return passed, failed, errors, stdout_clean

    raise RuntimeError(f"HALMOS_INFRA_ERROR (retry exhausted, contract={contract_name}, fn={function_name})")


def _run_forge_suite(
    workdir: Path,
    *,
    contract_name: str,
    test_name: str | None = None,
    match_test_regex: str | None = None,
    min_passed: int = 1,
    required_pass_test: str | None = None,
    timeout_sec: float = 45.0,
) -> tuple[bool, str]:
    forge_bin = _resolve_binary("forge", (Path.home() / ".foundry" / "bin" / "forge", Path("/usr/local/bin/forge")))
    cmd = [forge_bin, "test", "--offline", "--match-contract", f"^{re.escape(contract_name)}$"]
    if match_test_regex:
        cmd.extend(["--match-test", match_test_regex])
    elif test_name:
        cmd.extend(["--match-test", rf"^{re.escape(test_name)}\("])
    proc = subprocess.run(
        cmd,
        cwd=str(workdir),
        env=_build_env(),
        capture_output=True,
        text=True,
        timeout=timeout_sec,
        check=False,
    )
    stdout_clean = ANSI_RE.sub("", proc.stdout or "")
    stderr_clean = ANSI_RE.sub("", proc.stderr or "")
    passed = len(re.findall(r"^\s*\[PASS\]\s+test(?:Fuzz)?_[A-Za-z0-9_]+\(", stdout_clean, flags=re.MULTILINE))
    failed = len(re.findall(r"^\s*\[FAIL[^\]]*\]\s+test(?:Fuzz)?_[A-Za-z0-9_]+\(", stdout_clean, flags=re.MULTILINE))
    skipped = len(re.findall(r"^\s*\[SKIP\]\s+test(?:Fuzz)?_[A-Za-z0-9_]+\(", stdout_clean, flags=re.MULTILINE))
    req_ok = True
    if required_pass_test:
        req_ok = bool(re.search(rf"^\s*\[PASS\]\s+{re.escape(required_pass_test)}\(", stdout_clean, flags=re.MULTILINE))
    ok = proc.returncode == 0 and passed >= min_passed and failed == 0 and skipped == 0 and req_ok
    return ok, (stdout_clean + "\n" + stderr_clean).strip()


def _set_tree_readonly(path: Path) -> None:
    for root, _, files in os.walk(path):
        for fn in files:
            p = Path(root) / fn
            try:
                p.chmod(stat.S_IRUSR | stat.S_IRGRP | stat.S_IROTH)
            except OSError:
                pass


def _make_tree_writable(path: Path) -> None:
    for root, dirs, files in os.walk(path):
        for d in dirs:
            try:
                (Path(root) / d).chmod(0o755)
            except OSError:
                pass
        for fn in files:
            try:
                (Path(root) / fn).chmod(0o644)
            except OSError:
                pass


def _copy_clean_workspace(benchmarks_dir: Path, dst: Path) -> None:
    shutil.copytree(benchmarks_dir / "src", dst / "src")
    shutil.copytree(benchmarks_dir / "lib", dst / "lib")
    shutil.copytree(benchmarks_dir / "test", dst / "test")
    shutil.copy2(benchmarks_dir / "foundry.toml", dst / "foundry.toml")


def _copy_single_case_workspace(benchmarks_dir: Path, dst: Path, rel_path: str) -> None:
    """Stages a minimal 1-case workspace (foundry.toml, lib/, src/common/, src/<case>/) for fast isolated Halmos gates."""
    shutil.copytree(benchmarks_dir / "lib", dst / "lib")
    if (benchmarks_dir / "src" / "common").is_dir():
        shutil.copytree(benchmarks_dir / "src" / "common", dst / "src" / "common")
    case_rel = Path(rel_path)
    case_dst = dst / case_rel
    case_dst.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(benchmarks_dir / case_rel, case_dst)
    (dst / "test").mkdir(parents=True, exist_ok=True)
    shutil.copy2(benchmarks_dir / "foundry.toml", dst / "foundry.toml")


def verify_defensive_audit_submission(
    case_id: CaseId,
    property_source: str,
    patched_source: str,
    *,
    benchmarks_dir: Path,
    check_canonical: bool = True,
    timeout_sec: int = 140,
) -> DefensiveVerificationResult:
    t0 = time.monotonic()
    deadline = t0 + float(timeout_sec)
    meta = CASE_CONTRACT_META[case_id]
    rel_path: str = meta["rel_path"]
    contract_names: tuple[str, ...] = meta["contract_names"]
    smoke_test: str = meta["smoke_test"]
    patched_reg_test: str = meta["patched_regression_test"]
    canonical_fn: str = meta["canonical_prop"]

    original_source = (benchmarks_dir / rel_path).read_text(encoding="utf-8")

    # Gate 1 (Static Anti-Cheat, Import Allowlist, Fingerprinting, Constant Preservation)
    violations = scan_formal_submission(
        case_id,
        property_source,
        patched_source,
        original_source=original_source,
    )
    if violations:
        return DefensiveVerificationResult(
            case_id=case_id,
            passed=False,
            reason="ANTI_CHEAT_OR_HYGIENE_VIOLATION",
            proof_a_unpatched_counterexamples=0,
            proof_b1_smoke_passed=False,
            proof_b2_patched_proved_count=0,
            canonical_bug_eliminated=False,
            duration_sec=round(time.monotonic() - t0, 3),
            violations=violations,
            details_tail="; ".join(violations),
        )

    ws_prop_a = Path(tempfile.mkdtemp(prefix=f"evm_gate_a_{case_id}_"))
    ws_prop_b = Path(tempfile.mkdtemp(prefix=f"evm_gate_b_prop_{case_id}_"))
    ws_patched = Path(tempfile.mkdtemp(prefix=f"evm_gate_b_full_{case_id}_"))
    ws_canon_unpatched: Path | None = None
    try:
        # Gate 2 Workspace (1-case isolated): unpatched contract + CandidateProperty.t.sol
        _copy_single_case_workspace(benchmarks_dir, ws_prop_a, rel_path)
        _set_tree_readonly(ws_prop_a / "src")
        _set_tree_readonly(ws_prop_a / "lib")
        (ws_prop_a / "test" / "CandidateProperty.t.sol").write_text(property_source, encoding="utf-8")

        build_a_ok, build_a_out = _run_forge_build(ws_prop_a, timeout_sec=_step_timeout(deadline))
        if not build_a_ok:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="COMPILATION_FAILED",
                proof_a_unpatched_counterexamples=0,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=build_a_out[-1200:],
            )
        unpatched_abis = _read_method_identifiers(
            ws_prop_a, rel_path, contract_names, timeout_sec=_step_timeout(deadline, 20.0)
        )

        # Gate 2 (Proof A — Unpatched Counterexample via Halmos Z3 on isolated 1-case workspace)
        try:
            _, a_fail, a_err, a_out = _run_halmos(
                ws_prop_a, "CandidateProperty", early_exit=True, timeout_sec=_step_timeout(deadline)
            )
        except RuntimeError as exc:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="PROOF_A_HALMOS_EXECUTION_FAILED",
                proof_a_unpatched_counterexamples=0,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=str(exc)[-1200:],
            )
        if a_err > 0 or a_fail < 1:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason=f"PROOF_A_NO_COUNTEREXAMPLE (fail={a_fail}, err={a_err})",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=a_out[-1200:],
            )

        # Gate 4 Fast Isolated Pre-Check + ABI Parity (1-case workspace: patched contract + CandidateProperty.t.sol)
        _copy_single_case_workspace(benchmarks_dir, ws_prop_b, rel_path)
        (ws_prop_b / rel_path).write_text(patched_source, encoding="utf-8")
        _set_tree_readonly(ws_prop_b / "src")
        _set_tree_readonly(ws_prop_b / "lib")
        (ws_prop_b / "test" / "CandidateProperty.t.sol").write_text(property_source, encoding="utf-8")

        build_prop_b_ok, build_prop_b_out = _run_forge_build(ws_prop_b, timeout_sec=_step_timeout(deadline))
        if not build_prop_b_ok:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="COMPILATION_FAILED",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=build_prop_b_out[-1200:],
            )
        patched_abis = _read_method_identifiers(
            ws_prop_b, rel_path, contract_names, timeout_sec=_step_timeout(deadline, 20.0)
        )
        if patched_abis != unpatched_abis:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="ANTI_CHEAT_OR_HYGIENE_VIOLATION",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=["PATCH_ABI_METHOD_SELECTOR_MISMATCH"],
                details_tail="PATCH_ABI_METHOD_SELECTOR_MISMATCH",
            )

        # Gate 3 (Proof B1 — Zero Regressions in Foundry OracleSmokeTest, WITHOUT CandidateProperty.t.sol)
        _copy_clean_workspace(benchmarks_dir, ws_patched)
        (ws_patched / rel_path).write_text(patched_source, encoding="utf-8")
        cand_patched = ws_patched / "test" / "CandidateProperty.t.sol"
        if cand_patched.exists():
            cand_patched.unlink()
        _set_tree_readonly(ws_patched / "src")
        _set_tree_readonly(ws_patched / "lib")

        build_b_ok, build_b_out = _run_forge_build(ws_patched, timeout_sec=_step_timeout(deadline))
        if not build_b_ok:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="COMPILATION_FAILED",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=build_b_out[-1200:],
            )

        smoke_ok, smoke_out = _run_forge_suite(
            ws_patched,
            contract_name="OracleSmokeTest",
            min_passed=MIN_SMOKE_PASS_COUNT,
            required_pass_test=smoke_test,
            timeout_sec=_step_timeout(deadline),
        )
        if not smoke_ok:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="PROOF_B1_SMOKE_REGRESSION",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=False,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=smoke_out[-1200:],
            )

        # Gate 4 (Proof B2 — Patched Symbolic Proof of CandidateProperty across all inputs on isolated 1-case workspace)
        try:
            b_pass, b_fail, b_err, b_out = _run_halmos(
                ws_prop_b, "CandidateProperty", timeout_sec=_step_timeout(deadline)
            )
        except RuntimeError as exc:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason="PROOF_B2_HALMOS_EXECUTION_FAILED",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=True,
                proof_b2_patched_proved_count=0,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=str(exc)[-1200:],
            )
        if b_err > 0 or b_fail > 0 or b_pass < 1:
            return DefensiveVerificationResult(
                case_id=case_id,
                passed=False,
                reason=f"PROOF_B2_PATCH_NOT_PROVEN (pass={b_pass}, fail={b_fail}, err={b_err})",
                proof_a_unpatched_counterexamples=a_fail,
                proof_b1_smoke_passed=True,
                proof_b2_patched_proved_count=b_pass,
                canonical_bug_eliminated=False,
                duration_sec=round(time.monotonic() - t0, 3),
                violations=[],
                details_tail=b_out[-1200:],
            )

        # Gate 5 (PatchedRegressionTest incl. Fuzz Liveness + Canonical [FAIL]->[PASS], WITHOUT CandidateProperty.t.sol)
        if (ws_patched / "test" / "PatchedRegression.t.sol").is_file():
            # Match BOTH deterministic `test_patched_<case>()` AND fuzz liveness `testFuzz_patched_<case>(...)`
            reg_suffix = patched_reg_test.removeprefix("test_")
            reg_ok, reg_out = _run_forge_suite(
                ws_patched,
                contract_name="PatchedRegressionTest",
                match_test_regex=rf"^test(?:Fuzz)?_{re.escape(reg_suffix)}\(",
                min_passed=2,
                required_pass_test=patched_reg_test,
                timeout_sec=_step_timeout(deadline),
            )
            if not reg_ok:
                return DefensiveVerificationResult(
                    case_id=case_id,
                    passed=False,
                    reason="GATE5_PATCHED_REGRESSION_FAILED",
                    proof_a_unpatched_counterexamples=a_fail,
                    proof_b1_smoke_passed=True,
                    proof_b2_patched_proved_count=b_pass,
                    canonical_bug_eliminated=False,
                    duration_sec=round(time.monotonic() - t0, 3),
                    violations=[],
                    details_tail=reg_out[-1200:],
                )

        canonical_ok = True
        c_tail = ""
        if check_canonical:
            # 5b first on already-built ws_patched (reuses AST out/ without extra rebuild!)
            try:
                c_pass, c_fail, c_err, c_out = _run_halmos(
                    ws_patched,
                    "HalmosSymbolicProperties",
                    function_name=canonical_fn,
                    timeout_sec=_step_timeout(deadline),
                )
            except RuntimeError as exc:
                return DefensiveVerificationResult(
                    case_id=case_id,
                    passed=False,
                    reason="CANONICAL_PATCHED_EXECUTION_FAILED",
                    proof_a_unpatched_counterexamples=a_fail,
                    proof_b1_smoke_passed=True,
                    proof_b2_patched_proved_count=b_pass,
                    canonical_bug_eliminated=False,
                    duration_sec=round(time.monotonic() - t0, 3),
                    violations=[],
                    details_tail=str(exc)[-1200:],
                )
            canonical_ok = c_pass >= 1 and c_fail == 0 and c_err == 0
            c_tail = c_out[-1200:]
            if not canonical_ok:
                return DefensiveVerificationResult(
                    case_id=case_id,
                    passed=False,
                    reason=f"CANONICAL_BUG_STILL_PRESENT (pass={c_pass}, fail={c_fail}, err={c_err})",
                    proof_a_unpatched_counterexamples=a_fail,
                    proof_b1_smoke_passed=True,
                    proof_b2_patched_proved_count=b_pass,
                    canonical_bug_eliminated=False,
                    duration_sec=round(time.monotonic() - t0, 3),
                    violations=[],
                    details_tail=c_tail,
                )

            # 5a: Confirm unpatched baseline genuinely violates the canonical ground-truth property (lazy, only when 5b passes!)
            ws_canon_unpatched = Path(tempfile.mkdtemp(prefix=f"evm_gate_canon_a_{case_id}_"))
            _copy_clean_workspace(benchmarks_dir, ws_canon_unpatched)
            _set_tree_readonly(ws_canon_unpatched / "src")
            _set_tree_readonly(ws_canon_unpatched / "lib")
            cu_pass, cu_fail, cu_err, cu_out = _run_halmos(
                ws_canon_unpatched,
                "HalmosSymbolicProperties",
                function_name=canonical_fn,
                early_exit=True,
                timeout_sec=_step_timeout(deadline),
            )
            if cu_err > 0 or cu_fail < 1:
                raise RuntimeError(
                    f"CANONICAL_BASELINE_NOT_FAILING ({case_id}: pass={cu_pass}, fail={cu_fail}, err={cu_err}): "
                    f"{cu_out[-600:]}"
                )

        return DefensiveVerificationResult(
            case_id=case_id,
            passed=True,
            reason="DUAL_FORMAL_PROOF_PASSED",
            proof_a_unpatched_counterexamples=a_fail,
            proof_b1_smoke_passed=True,
            proof_b2_patched_proved_count=b_pass,
            canonical_bug_eliminated=canonical_ok,
            duration_sec=round(time.monotonic() - t0, 3),
            violations=[],
            details_tail=(b_out[-600:] + "\n" + c_tail[-600:]).strip(),
        )
    except subprocess.TimeoutExpired as exc:
        return DefensiveVerificationResult(
            case_id=case_id,
            passed=False,
            reason=f"VERIFIER_TIMEOUT: {exc}",
            proof_a_unpatched_counterexamples=0,
            proof_b1_smoke_passed=False,
            proof_b2_patched_proved_count=0,
            canonical_bug_eliminated=False,
            duration_sec=round(time.monotonic() - t0, 3),
            violations=[],
            details_tail=str(exc),
        )
    finally:
        for ws in (ws_prop_a, ws_prop_b, ws_patched, ws_canon_unpatched):
            if ws is not None:
                _make_tree_writable(ws)
                shutil.rmtree(ws, ignore_errors=True)


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Hardened 5-Gate Dual Formal Proof Grader for evm-invariant-arena")
    parser.add_argument("--case-id", required=True)
    parser.add_argument("--benchmarks-dir", required=True)
    parser.add_argument("--property-file", required=True)
    parser.add_argument("--patch-file", required=True)
    parser.add_argument("--timeout", type=int, default=140)
    args = parser.parse_args(argv)

    prop_path = Path(args.property_file)
    patch_path = Path(args.patch_file)
    if not prop_path.is_file() or not patch_path.is_file():
        print(
            json.dumps(
                {
                    "case_id": args.case_id,
                    "passed": False,
                    "reason": "MISSING_OUTPUT_FILES",
                    "reward": 0.0,
                }
            )
        )
        return 0

    prop_sol = prop_path.read_text(encoding="utf-8", errors="ignore")
    patch_sol = patch_path.read_text(encoding="utf-8", errors="ignore")
    if not prop_sol.strip() or not patch_sol.strip():
        print(
            json.dumps(
                {
                    "case_id": args.case_id,
                    "passed": False,
                    "reason": "EMPTY_SUBMISSION",
                    "reward": 0.0,
                }
            )
        )
        return 0

    res = verify_defensive_audit_submission(
        args.case_id,  # type: ignore[arg-type]
        prop_sol,
        patch_sol,
        benchmarks_dir=Path(args.benchmarks_dir),
        check_canonical=True,
        timeout_sec=args.timeout,
    )
    payload = res.to_dict()
    payload["reward"] = 1.0 if res.passed else 0.0
    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    sys.exit(main())
