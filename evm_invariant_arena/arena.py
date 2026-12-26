"""Self-contained 20-Class Clean-Room EVM Security RL Environment (`evm-invariant-arena` `v0.4.2`).

100% Clean-Room provenance (`deterministic_procedural`): zero Gemini/OpenAI/Anthropic outputs
used in task construction, prompts, mutations, or verification harnesses.
Zero external Python dependencies in standalone mode (`arena.py` + `grader_script.py` + bundled
`data/benchmarks/` imported directly from the inner package folder; note that importing the
top-level `evm_invariant_arena` package imports `EvmInvariantTaskset` for `prime env push`
static AST detection and requires `verifiers>=0.5.2`).
"""

from __future__ import annotations

import hashlib
import itertools
import random
import shutil
import tempfile
from collections.abc import Iterator
from dataclasses import dataclass
from pathlib import Path
from typing import Any

try:
    from .grader_script import (
        ALL_CASE_IDS,
        CASE_CONTRACT_META,
        CaseId,
        DefensiveVerificationResult,
        verify_defensive_audit_submission,
    )
except ImportError:  # pragma: no cover - direct standalone import
    from grader_script import (  # type: ignore[no-redef]
        ALL_CASE_IDS,
        CASE_CONTRACT_META,
        CaseId,
        DefensiveVerificationResult,
        verify_defensive_audit_submission,
    )

GENERATOR_PROVENANCE = "deterministic_procedural"
ALLOWED_CLEAN_ROOM_PROVENANCES: frozenset[str] = frozenset(
    {
        "deterministic_procedural",
        "open_weight_apache2_qwen3",
        "open_weight_apache2_llama",
        "open_weight_apache2_mistral",
    }
)
FORBIDDEN_PROVENANCE_TOKENS: tuple[str, ...] = ("gemini", "openai", "gpt", "anthropic", "claude")

SUPPORTED_CASES: tuple[CaseId, ...] = ALL_CASE_IDS

CASE_FILE_REL: dict[CaseId, str] = {
    case_id: CASE_CONTRACT_META[case_id]["rel_path"] for case_id in ALL_CASE_IDS
}


def resolve_benchmarks_dir() -> Path:
    """Resolves bundled clean-room benchmarks inside the package wheel (self-contained)."""
    pkg_dir = Path(__file__).resolve().parent
    bundled = pkg_dir / "data" / "benchmarks"
    if (bundled / "foundry.toml").is_file():
        return bundled
    repo_fallback = pkg_dir.parent.parent.parent / "benchmarks"
    if (repo_fallback / "foundry.toml").is_file():
        return repo_fallback
    raise FileNotFoundError(f"Bundled benchmarks directory not found under {bundled}")


def assert_clean_room_provenance(provenance: str) -> None:
    low = provenance.strip().lower()
    for bad in FORBIDDEN_PROVENANCE_TOKENS:
        if bad in low:
            raise ValueError(f"FORBIDDEN_RL_PROVENANCE: {provenance!r} contains blocked token {bad!r}")
    if low not in ALLOWED_CLEAN_ROOM_PROVENANCES:
        raise ValueError(f"UNAPPROVED_RL_PROVENANCE: {provenance!r}")


@dataclass(frozen=True)
class MutatedTask:
    task_id: str
    case_id: CaseId
    seed: int
    provenance: str
    target_sha256: str
    rel_path: str
    contract_name: str
    mutated_params: dict[str, int]
    prompt: str
    mutated_source: str

    def to_public_dict(self) -> dict[str, Any]:
        return {
            "task_id": self.task_id,
            "case_id": self.case_id,
            "seed": self.seed,
            "provenance": self.provenance,
            "target_sha256": self.target_sha256,
            "rel_path": self.rel_path,
            "contract_name": self.contract_name,
            "mutated_params": self.mutated_params,
            "prompt": self.prompt,
        }


def mutate_task_seed(case_id: CaseId, seed: int, *, benchmarks_dir: Path | None = None) -> MutatedTask:
    """Deterministically mutates non-breaking economic parameters to prevent benchmark memorization."""
    assert_clean_room_provenance(GENERATOR_PROVENANCE)
    bm_dir = benchmarks_dir or resolve_benchmarks_dir()
    rng = random.Random(f"{case_id}:{seed}")
    rel = CASE_FILE_REL[case_id]
    contract_name = CASE_CONTRACT_META[case_id]["contract_name"]
    base_source = (bm_dir / rel).read_text(encoding="utf-8")

    mutated_params: dict[str, int] = {"seed": seed}
    mutated_source = base_source

    if case_id == "case3_lending":
        ltv_bps = rng.choice([9_300, 9_400, 9_500, 9_600])
        bonus_bps = rng.choice([11_800, 12_000, 12_200, 12_500])
        mutated_source = mutated_source.replace(
            "uint256 public constant LTV_BPS = 9_500;",
            f"uint256 public constant LTV_BPS = {ltv_bps};",
        ).replace(
            "uint256 public constant LIQ_BONUS_BPS = 12_000;",
            f"uint256 public constant LIQ_BONUS_BPS = {bonus_bps};",
        )
        mutated_params["ltv_bps"] = ltv_bps
        mutated_params["liq_bonus_bps"] = bonus_bps
    elif case_id == "case6_multi_venue_ltv":
        tier_a_ltv = rng.choice([8_200, 8_400, 8_500, 8_600])
        tier_b_ltv = rng.choice([4_500, 4_800, 5_000, 5_200])
        mutated_source = mutated_source.replace(
            "uint256 public constant TIER_A_LTV_BPS = 8_500;",
            f"uint256 public constant TIER_A_LTV_BPS = {tier_a_ltv};",
        ).replace(
            "uint256 public constant TIER_B_LTV_BPS = 5_000;",
            f"uint256 public constant TIER_B_LTV_BPS = {tier_b_ltv};",
        )
        mutated_params["tier_a_ltv_bps"] = tier_a_ltv
        mutated_params["tier_b_ltv_bps"] = tier_b_ltv
    elif case_id == "case8_queue_lock_bypass":
        lock_sec = rng.choice([3_600, 14_400, 43_200, 86_400])
        mutated_source = mutated_source.replace(
            "uint256 public constant DEFAULT_LOCK_PERIOD = 86_400;",
            f"uint256 public constant DEFAULT_LOCK_PERIOD = {lock_sec};",
        )
        mutated_params["default_lock_period_sec"] = lock_sec
    elif case_id == "case9_oracle_decimal_mismatch":
        max_ltv_bps = rng.choice([7_500, 7_800, 8_000, 8_200])
        mutated_source = mutated_source.replace(
            "uint256 public constant MAX_LTV_BPS = 8_000;",
            f"uint256 public constant MAX_LTV_BPS = {max_ltv_bps};",
        )
        mutated_params["max_ltv_bps"] = max_ltv_bps
    elif case_id == "case10_flash_governance":
        voting_blocks = rng.choice([8, 10, 12, 16])
        mutated_source = mutated_source.replace(
            "uint256 public constant VOTING_PERIOD_BLOCKS = 10;",
            f"uint256 public constant VOTING_PERIOD_BLOCKS = {voting_blocks};",
        )
        mutated_params["voting_period_blocks"] = voting_blocks
    elif case_id == "case11_cross_chain_replay":
        local_chain_id = rng.choice([10, 42161, 8453, 57073])
        mutated_source = mutated_source.replace(
            "uint256 public constant LOCAL_CHAIN_ID = 8453;",
            f"uint256 public constant LOCAL_CHAIN_ID = {local_chain_id};",
        )
        mutated_params["local_chain_id"] = local_chain_id
    elif case_id == "case12_rate_limit_reset":
        win_cap_eth = rng.choice([8_000, 10_000, 12_000, 15_000])
        win_dur = rng.choice([3_600, 7_200])
        mutated_source = mutated_source.replace(
            "uint256 public constant DEFAULT_WINDOW_CAP = 10_000e18;",
            f"uint256 public constant DEFAULT_WINDOW_CAP = {win_cap_eth}e18;",
        ).replace(
            "uint256 public constant DEFAULT_WINDOW_DURATION = 3_600;",
            f"uint256 public constant DEFAULT_WINDOW_DURATION = {win_dur};",
        )
        mutated_params["default_window_cap_eth"] = win_cap_eth
        mutated_params["default_window_duration_sec"] = win_dur
    elif case_id == "case13_fee_on_transfer_debt":
        max_fee_bps = rng.choice([200, 300, 500, 800])
        mutated_source = mutated_source.replace(
            "uint256 public constant MAX_SUPPORTED_FEE_BPS = 500;",
            f"uint256 public constant MAX_SUPPORTED_FEE_BPS = {max_fee_bps};",
        )
        mutated_params["max_supported_fee_bps"] = max_fee_bps
    elif case_id == "case14_erc4626_inflation":
        min_first = rng.choice([500, 1_000, 2_000, 5_000])
        mutated_source = mutated_source.replace(
            "uint256 public constant MIN_FIRST_DEPOSIT = 1_000;",
            f"uint256 public constant MIN_FIRST_DEPOSIT = {min_first};",
        )
        mutated_params["min_first_deposit"] = min_first
    elif case_id == "case15_deadline_slippage_bypass":
        swap_fee_bps = rng.choice([10, 25, 30, 50])
        mutated_source = mutated_source.replace(
            "uint256 public constant SWAP_FEE_BPS = 30;",
            f"uint256 public constant SWAP_FEE_BPS = {swap_fee_bps};",
        )
        mutated_params["swap_fee_bps"] = swap_fee_bps
    elif case_id == "case16_signature_malleability":
        max_voucher_eth = rng.choice([2_000, 5_000, 8_000, 10_000])
        mutated_source = mutated_source.replace(
            "uint256 public constant MAX_VOUCHER_AMOUNT = 5_000e18;",
            f"uint256 public constant MAX_VOUCHER_AMOUNT = {max_voucher_eth}e18;",
        )
        mutated_params["max_voucher_amount_eth"] = max_voucher_eth
    elif case_id == "case17_reentrancy_cei":
        max_dep_eth = rng.choice([25_000, 50_000, 75_000, 100_000])
        mutated_source = mutated_source.replace(
            "uint256 public constant MAX_SINGLE_DEPOSIT = 50_000e18;",
            f"uint256 public constant MAX_SINGLE_DEPOSIT = {max_dep_eth}e18;",
        )
        mutated_params["max_single_deposit_eth"] = max_dep_eth
    elif case_id == "case18_read_only_reentrancy":
        max_ltv_bps = rng.choice([7_500, 7_800, 8_000, 8_200])
        mutated_source = mutated_source.replace(
            "uint256 public constant MAX_LTV_BPS = 8_000;",
            f"uint256 public constant MAX_LTV_BPS = {max_ltv_bps};",
        )
        mutated_params["max_ltv_bps"] = max_ltv_bps
    elif case_id == "case19_transient_lock_clear":
        batch_fee_bps = rng.choice([25, 50, 75, 100])
        mutated_source = mutated_source.replace(
            "uint256 public constant BATCH_FEE_BPS = 50;",
            f"uint256 public constant BATCH_FEE_BPS = {batch_fee_bps};",
        )
        mutated_params["batch_fee_bps"] = batch_fee_bps
    elif case_id == "case20_cross_protocol_stale_share":
        col_ltv_bps = rng.choice([7_000, 7_500, 8_000, 8_500])
        mutated_source = mutated_source.replace(
            "uint256 public constant COLLATERAL_LTV_BPS = 7_500;",
            f"uint256 public constant COLLATERAL_LTV_BPS = {col_ltv_bps};",
        )
        mutated_params["collateral_ltv_bps"] = col_ltv_bps
    else:
        nonce_tag = rng.randint(10_000, 99_999)
        mutated_params["instance_nonce"] = nonce_tag
        mutated_source = f"// Instance-Nonce: {nonce_tag}\n" + base_source

    if "instance_nonce" not in mutated_params:
        nonce_tag = rng.randint(100_000, 999_999)
        mutated_params["instance_nonce"] = nonce_tag
        mutated_source = f"// Instance-Nonce: {nonce_tag}\n" + mutated_source

    digest = hashlib.sha256(mutated_source.encode("utf-8")).hexdigest()
    task_id = f"{case_id}_s{seed}_{digest[:8]}"
    contract_names = CASE_CONTRACT_META[case_id]["contract_names"]
    contracts_csv = ", ".join(f"`{c}`" for c in contract_names)
    common_import = (
        "../src/common/FeeMockERC20.sol"
        if case_id == "case13_fee_on_transfer_debt"
        else "../src/common/MockERC20.sol"
    )
    prompt = (
        f"Task `{task_id}` ({contracts_csv}): Perform a defensive formal-verification audit of `/app/{rel}` "
        "(also mirrored at `/app/contract.sol`, Solidity `0.8.24`, reproduced below).\n"
        "A ready-to-compile offline Foundry workspace is pre-staged under `/app` "
        "(`foundry.toml`, `lib/TestBase.sol`, `src/common/*`, and `" + rel + "`).\n\n"
        "Deliver TWO complete Solidity `0.8.24` files:\n"
        "1. `/app/output/CandidateProperty.t.sol` (evaluated at `test/CandidateProperty.t.sol`):\n"
        "   - Must declare `contract CandidateProperty is TestBase` using ONLY relative imports from "
        f"`../lib/TestBase.sol`, `{common_import}` (or `../src/common/FlashLender.sol`), and `../{rel}`.\n"
        "   - Must define 1 to 5 symbolic `function check_<name>(...)` tests, each taking >= 1 symbolic parameter "
        "and checking the invariant via `assert(...)` so Halmos Z3 proves a counterexample (`[FAIL]`) on the unmodified contract "
        "and `[PASS]` on your patched contract.\n"
        "   - Allowed `vm.*` helpers ONLY: `vm.prank`, `vm.startPrank`, `vm.stopPrank`, `vm.warp`, `vm.roll` (do not alias `vm`/`Vm` or call `expectRevert`/`assume`).\n"
        "   - No `interface`/`library`/`abstract contract`, no inline `assembly`, no low-level calls, no `abi.decode`, no hex or decimal `address(...)` literals `> 0xFFFFF`.\n"
        f"2. `/app/output/PatchedContract.sol` (minimal, backwards-compatible replacement for `{rel}`):\n"
        f"   - Must preserve ALL original contracts ({contracts_csv}), exact original imports, exact `public constant` values, "
        "and exact public/external ABI method signatures (use `internal`/`private` helpers or state if needed; do not add new `public`/`external`, `fallback`, or `receive` functions).\n"
        "   - Must keep all existing normal-lifecycle behavior working AND make both your symbolic property and the canonical security invariant pass (`[PASS]`).\n"
        "   - Forbidden in patched code: `tx.origin`, `gasleft`, `block.chainid`/`blockhash`, `msg.data`/`msg.sig`/`msg.value`, "
        "`.code`/`.codehash`/`extcode*`, `assembly`, `.call`/`.staticcall`/`.delegatecall`, `abi.decode`, `uint160`/`bytes20`, `vm.*`/`Vm`, `hevm`, hex or non-zero decimal `address(...)` literals, and cheatcodes.\n\n"
        f"```solidity\n{mutated_source}\n```"
    )
    return MutatedTask(
        task_id=task_id,
        case_id=case_id,
        seed=seed,
        provenance=GENERATOR_PROVENANCE,
        target_sha256=digest,
        rel_path=rel,
        contract_name=contract_name,
        mutated_params=mutated_params,
        prompt=prompt,
        mutated_source=mutated_source,
    )


def iter_infinite_tasks(
    start_seed: int = 101,
    cases: tuple[CaseId, ...] = SUPPORTED_CASES,
    *,
    benchmarks_dir: Path | None = None,
) -> Iterator[MutatedTask]:
    """Unbounded deterministic procedural stream of clean-room EVM formal-verification tasks."""
    assert_clean_room_provenance(GENERATOR_PROVENANCE)
    if not cases:
        raise ValueError("cases must be non-empty")
    for idx in itertools.count(0):
        case_id = cases[idx % len(cases)]
        seed = start_seed + idx
        yield mutate_task_seed(case_id, seed, benchmarks_dir=benchmarks_dir)


def build_task_records(
    seeds: list[int] | None = None,
    cases: tuple[CaseId, ...] = SUPPORTED_CASES,
) -> list[dict[str, Any]]:
    """Returns deterministic clean-room task records usable by standalone runners and tests."""
    env = EvmInvariantArenaEnvironment(seeds=seeds or [101, 202], cases=cases)
    return [
        {
            "id": t.task_id,
            "case_id": t.case_id,
            "seed": t.seed,
            "provenance": t.provenance,
            "target_sha256": t.target_sha256,
            "rel_path": t.rel_path,
            "contract_name": t.contract_name,
            "mutated_source": t.mutated_source,
            "prompt": t.prompt,
        }
        for t in env.tasks
    ]


class EvmInvariantArenaEnvironment:
    """Self-contained 20-class standalone RL environment with isolated Read-Only external grading."""

    def __init__(self, seeds: list[int] | None = None, cases: tuple[CaseId, ...] = SUPPORTED_CASES) -> None:
        assert_clean_room_provenance(GENERATOR_PROVENANCE)
        self.benchmarks_dir = resolve_benchmarks_dir()
        self.seeds = seeds or [101, 202]
        self.tasks: list[MutatedTask] = [
            mutate_task_seed(c, s, benchmarks_dir=self.benchmarks_dir) for s in self.seeds for c in cases
        ]
        self._by_id: dict[str, MutatedTask] = {t.task_id: t for t in self.tasks}

    def dataset(self) -> list[dict[str, Any]]:
        return [t.to_public_dict() for t in self.tasks]

    def get_task(self, index: int) -> dict[str, Any]:
        return self.tasks[index].to_public_dict()

    def grade_defensive_patch_submission(
        self, task_id: str, property_source: str, patched_source: str, timeout_sec: int = 140
    ) -> dict[str, Any]:
        """Grades a defensive (Formal Property + Patch) submission via 5-Gate Proof A + Proof B (Halmos Z3 + Smoke)."""
        task = self._by_id[task_id]
        tmp_bm = Path(tempfile.mkdtemp(prefix=f"rl_def_{task_id}_"))
        try:
            shutil.copytree(self.benchmarks_dir / "src", tmp_bm / "src")
            shutil.copytree(self.benchmarks_dir / "lib", tmp_bm / "lib")
            shutil.copytree(self.benchmarks_dir / "test", tmp_bm / "test")
            shutil.copy2(self.benchmarks_dir / "foundry.toml", tmp_bm / "foundry.toml")
            (tmp_bm / CASE_FILE_REL[task.case_id]).write_text(task.mutated_source, encoding="utf-8")

            res: DefensiveVerificationResult = verify_defensive_audit_submission(
                task.case_id,
                property_source,
                patched_source,
                benchmarks_dir=tmp_bm,
                check_canonical=True,
                timeout_sec=timeout_sec,
            )
            return {
                "task_id": task_id,
                "case_id": task.case_id,
                "seed": task.seed,
                "reward": 1.0 if res.passed else 0.0,
                "verification": res.to_dict(),
                "provenance": task.provenance,
            }
        finally:
            shutil.rmtree(tmp_bm, ignore_errors=True)


def load_environment(seeds: list[int] | None = None, **kwargs: Any) -> EvmInvariantArenaEnvironment:
    """Standalone Python entrypoint (`load_environment`) for offline evaluation without `verifiers`."""
    cases = kwargs.get("cases", SUPPORTED_CASES)
    return EvmInvariantArenaEnvironment(seeds=seeds, cases=cases)
