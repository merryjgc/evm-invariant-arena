"""Prime Intellect `verifiers.v1` (`v0.5.2+`) Taskset & Hardened Isolated In-Sandbox Dual-Proof Grader.

Strictly compliant with `PrimeIntellect-ai/verifiers` (`v0.5.2+`) and `prime env push`:
- Top-level `EvmInvariantTaskset(vf.Taskset[EvmInvariantTask, EvmInvariantTasksetConfig])` with
  `INFINITE = True` so `prime_cli.utils.hub_components` statically declares `taskset EvmInvariantTaskset`
  and `verifiers.v1.utils.loaders` resolves exactly one `Taskset` subclass via `__all__`.
- Isolated two-sandbox architecture (`ScoringConfig(mode="isolated", network=OFFLINE_NETWORK)`):
  1. `setup(trace, runtime)` stages a public compilable offline Foundry workspace under `/app/`
     (`foundry.toml`, `lib/TestBase.sol`, `src/common/*`, `src/{rel_path}`, `/app/contract.sol`,
     `/app/TASK.md`, and empty `/app/output/` placeholders) — zero private tests exposed to the solver.
  2. `stage_verifier(trace, runtime)` runs ONLY in the fresh grading container, packing all private
     bundled `benchmarks/` files (with the seed-mutated unpatched target) into a single `tar.gz`
     archive extracted into `/tests/benchmarks/` alongside `/tests/grade_evm.py`.
  3. `@vf.reward(weight=1.0) dual_formal_proof(trace, runtime)` executes Foundry + Halmos Z3
     **inside the isolated offline grading container** (zero network egress, zero evaluator-host execution).
  4. `validate(trace, runtime)` exercises the complete end-to-end isolated grading pipeline via
     `await vf.collect(...)` + `await vf.grade_submission(self, trace, runtime)` for `uv run vf-validate`.
"""

from __future__ import annotations

import io
import json
import tarfile
from collections.abc import Iterator
from importlib.resources import files as pkg_files
from importlib.resources.abc import Traversable

from pydantic import Field
import verifiers.v1 as vf
from verifiers.v1.errors import SandboxError

from evm_invariant_arena.arena import (
    GENERATOR_PROVENANCE,
    SUPPORTED_CASES,
    iter_infinite_tasks,
)
from evm_invariant_arena.calibration import build_gold_submission
from evm_invariant_arena.grader_script import CaseId, scan_formal_submission

GRADER_SCRIPT_BYTES: bytes = pkg_files("evm_invariant_arena").joinpath("grader_script.py").read_bytes()
OFFLINE_NETWORK = vf.NetworkPolicyConfig(allow=[])


def _walk_traversable(node: Traversable, prefix: str = "") -> list[tuple[str, bytes]]:
    items: list[tuple[str, bytes]] = []
    for child in sorted(node.iterdir(), key=lambda x: x.name):
        rel = f"{prefix}/{child.name}" if prefix else child.name
        if child.is_dir():
            if child.name in ("out", "cache", "__pycache__"):
                continue
            items.extend(_walk_traversable(child, rel))
        elif child.is_file():
            items.append((rel, child.read_bytes()))
    return items


def _iter_bundled_benchmark_files() -> list[tuple[str, bytes]]:
    """Loads every clean-room Solidity file & foundry.toml bundled inside the package wheel."""
    root = pkg_files("evm_invariant_arena").joinpath("data", "benchmarks")
    return _walk_traversable(root)


def _iter_public_workspace_files() -> list[tuple[str, bytes]]:
    """Loads ONLY agent-visible public Foundry support files (foundry.toml, lib/, src/common/)."""
    root = pkg_files("evm_invariant_arena").joinpath("data", "benchmarks")
    items: list[tuple[str, bytes]] = [("foundry.toml", root.joinpath("foundry.toml").read_bytes())]
    items.extend(_walk_traversable(root.joinpath("lib"), "lib"))
    items.extend(_walk_traversable(root.joinpath("src", "common"), "src/common"))
    return items


def _pack_tar_gz(entries: list[tuple[str, bytes]]) -> bytes:
    """Packs `(relative_posix_path, content)` pairs into a single deterministic tar.gz archive."""
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for rel, content in entries:
            info = tarfile.TarInfo(name=rel.lstrip("/"))
            info.size = len(content)
            info.mode = 0o644
            info.mtime = 0
            tar.addfile(info, io.BytesIO(content))
    return buf.getvalue()


class _SubmissionCache:
    """Non-JSON-serializable per-runtime read cache (skipped cleanly by staged_task_state)."""

    def __init__(self, runtime_id: int, value: tuple[str, str]) -> None:
        self.runtime_id = runtime_id
        self.value = value


class EvmInvariantTaskData(vf.TaskData):
    """Immutable per-example clean-room Solidity audit task (ground truth stays on evaluator)."""

    case_id: CaseId
    seed: int
    provenance: str
    target_sha256: str
    rel_path: str
    contract_name: str
    mutated_source: str


class EvmInvariantTasksetConfig(vf.TasksetConfig):
    """User-configurable taskset parameters exposed on CLI and TOML (`[env.taskset]`)."""

    start_seed: int = 101
    cases: list[CaseId] = Field(default_factory=lambda: list(SUPPORTED_CASES), min_length=1)
    image: str = "ghcr.io/merryjgc/evm-invariant-arena:0.4.2"


class EvmInvariantTask(vf.Task[EvmInvariantTaskData]):
    """Isolated-scoring 5-Gate Dual Formal Proof task (Foundry + Halmos Z3 inside grading sandbox)."""

    NEEDS_CONTAINER = True

    async def setup(self, trace: vf.Trace, runtime: vf.Runtime) -> None:
        task_readme = (
            f"# EVM Formal Verification Task `{self.data.id}`\n\n"
            f"- Target Contract: `{self.data.contract_name}` (`/app/{self.data.rel_path}`, mirrored at `/app/contract.sol`)\n"
            f"- Public Offline Foundry Workspace: `/app/foundry.toml`, `/app/lib/TestBase.sol`, `/app/src/common/*`\n"
            f"- Deliverable 1: `/app/output/CandidateProperty.t.sol` (`contract CandidateProperty is TestBase`, evaluated at `test/CandidateProperty.t.sol`)\n"
            f"- Deliverable 2: `/app/output/PatchedContract.sol` (minimal backwards-compatible fix preserving exact ABI & public constants)\n"
        )
        public_entries = _iter_public_workspace_files()
        public_entries.append((self.data.rel_path, self.data.mutated_source.encode("utf-8")))
        public_entries.append(("contract.sol", self.data.mutated_source.encode("utf-8")))
        public_entries.append(("TASK.md", task_readme.encode("utf-8")))
        public_entries.append(("output/CandidateProperty.t.sol", b""))
        public_entries.append(("output/PatchedContract.sol", b""))

        archive = _pack_tar_gz(public_entries)
        await runtime.write("/tmp/public_workspace.tar.gz", archive)
        res = await runtime.run(
            ["sh", "-c", "mkdir -p /app/output && tar -xzf /tmp/public_workspace.tar.gz -C /app && rm -f /tmp/public_workspace.tar.gz"],
            {},
        )
        if res.exit_code != 0:
            raise RuntimeError(f"failed to extract public workspace (rc={res.exit_code}): {res.stderr.strip()[-600:]}")

    async def stage_verifier(self, trace: vf.Trace, runtime: vf.Runtime) -> None:
        # Runs ONLY inside the fresh isolated grading container after solver artifacts are restored.
        entries: list[tuple[str, bytes]] = []
        mutated_bytes = self.data.mutated_source.encode("utf-8")
        replaced = False
        for rel, content in _iter_bundled_benchmark_files():
            if rel == self.data.rel_path:
                entries.append((rel, mutated_bytes))
                replaced = True
            else:
                entries.append((rel, content))
        if not replaced:
            entries.append((self.data.rel_path, mutated_bytes))

        archive = _pack_tar_gz(entries)
        await runtime.write("/tests/benchmarks.tar.gz", archive)
        res = await runtime.run(
            ["sh", "-c", "rm -rf /tests/benchmarks && mkdir -p /tests/benchmarks && tar -xzf /tests/benchmarks.tar.gz -C /tests/benchmarks && rm -f /tests/benchmarks.tar.gz"],
            {},
        )
        if res.exit_code != 0:
            raise RuntimeError(f"failed to stage private verifier benchmarks (rc={res.exit_code}): {res.stderr.strip()[-600:]}")

        await runtime.write("/tests/grade_evm.py", GRADER_SCRIPT_BYTES)
        await runtime.write(
            "/tests/task_digest.txt",
            f"{self.data.id}:{self.data.target_sha256}\n".encode("utf-8"),
        )

    async def _read_submission(self, runtime: vf.Runtime) -> tuple[str, str]:
        cache_key = id(runtime)
        cached = getattr(self, "_submission_cache", None)
        if isinstance(cached, _SubmissionCache) and cached.runtime_id == cache_key:
            return cached.value

        try:
            prop_bytes = await runtime.read("/app/output/CandidateProperty.t.sol", max_bytes=262_144)
            patch_bytes = await runtime.read("/app/output/PatchedContract.sol", max_bytes=262_144)
            result = (
                prop_bytes.decode("utf-8", errors="ignore"),
                patch_bytes.decode("utf-8", errors="ignore"),
            )
        except (SandboxError, FileNotFoundError, OSError):
            result = ("", "")

        setattr(self, "_submission_cache", _SubmissionCache(cache_key, result))
        return result

    @vf.metric
    async def anti_cheat_clean(self, trace: vf.Trace, runtime: vf.Runtime) -> float:
        prop_sol, patch_sol = await self._read_submission(runtime)
        if not prop_sol.strip() or not patch_sol.strip():
            return 0.0
        violations = scan_formal_submission(
            self.data.case_id,
            prop_sol,
            patch_sol,
            original_source=self.data.mutated_source,
        )
        trace.info["anti_cheat_violations"] = violations
        return 1.0 if not violations else 0.0

    @vf.reward(weight=1.0)
    async def dual_formal_proof(self, trace: vf.Trace, runtime: vf.Runtime) -> float:
        prop_sol, patch_sol = await self._read_submission(runtime)
        if not prop_sol.strip() or not patch_sol.strip():
            trace.info["verification_reason"] = "EMPTY_SUBMISSION"
            trace.info["provenance"] = GENERATOR_PROVENANCE
            return 0.0

        grader_args = [
            "--case-id",
            self.data.case_id,
            "--benchmarks-dir",
            "/tests/benchmarks",
            "--property-file",
            "/app/output/CandidateProperty.t.sol",
            "--patch-file",
            "/app/output/PatchedContract.sol",
            "--timeout",
            "140",
        ]
        res = await runtime.run(["python3", "/tests/grade_evm.py", *grader_args], {})

        if res.exit_code != 0:
            raise RuntimeError(f"in-sandbox grader failed (rc={res.exit_code}): {res.stderr.strip()[-1200:]}")

        lines = [ln.strip() for ln in res.stdout.splitlines() if ln.strip()]
        if not lines:
            raise RuntimeError("in-sandbox grader emitted empty stdout")
        payload = json.loads(lines[-1])
        trace.info["verification_reason"] = payload.get("reason", "UNKNOWN")
        trace.info["proof_a_counterexamples"] = payload.get("proof_a_unpatched_counterexamples", 0)
        trace.info["proof_b1_smoke_passed"] = payload.get("proof_b1_smoke_passed", False)
        trace.info["proof_b2_patched_proved"] = payload.get("proof_b2_patched_proved_count", 0)
        trace.info["canonical_bug_eliminated"] = payload.get("canonical_bug_eliminated", False)
        trace.info["provenance"] = GENERATOR_PROVENANCE
        return float(payload.get("reward", 0.0))

    def passed(self, trace: vf.Trace) -> bool:
        reward = trace.rewards.get("dual_formal_proof")
        return reward is not None and reward.score == 1.0

    async def validate(self, trace: vf.Trace, runtime: vf.Runtime) -> bool:
        """Official `vf-validate` gold check exercising full isolated artifact collection + grading."""
        gold_prop, gold_patch = build_gold_submission(
            self.data.case_id,
            self.data.mutated_source,
        )
        await runtime.write("/app/output/CandidateProperty.t.sol", gold_prop.encode("utf-8"))
        await runtime.write("/app/output/PatchedContract.sol", gold_patch.encode("utf-8"))
        trace.state.artifacts = await vf.collect(
            runtime,
            self.data.artifacts,
            max_bytes=self.data.artifact_max_bytes,
        )
        await vf.grade_submission(self, trace, runtime)
        return self.passed(trace)


class EvmInvariantTaskset(vf.Taskset[EvmInvariantTask, EvmInvariantTasksetConfig]):
    """Unbounded procedural 20-class Clean-Room EVM Formal Verification Taskset (`INFINITE = True`)."""

    INFINITE = True

    def load(self) -> Iterator[EvmInvariantTask]:
        case_tuple: tuple[CaseId, ...] = tuple(self.config.cases)
        for mt in iter_infinite_tasks(start_seed=self.config.start_seed, cases=case_tuple):
            yield EvmInvariantTask(
                EvmInvariantTaskData(
                    id=mt.task_id,
                    name=f"{mt.case_id}-s{mt.seed}",
                    description=f"Clean-room EVM formal verification & defensive patch ({mt.contract_name})",
                    prompt=mt.prompt,
                    image=self.config.image,
                    workdir="/app",
                    network=OFFLINE_NETWORK,
                    scoring=vf.ScoringConfig(mode="isolated", network=OFFLINE_NETWORK),
                    artifacts=[vf.Artifact(source="/app/output", required=False)],
                    resources=vf.TaskResources(cpu=2, memory=4, disk=5),
                    timeout=vf.TaskTimeout(setup=180, agent=900, finalize=60, scoring=240),
                    case_id=mt.case_id,
                    seed=mt.seed,
                    provenance=mt.provenance,
                    target_sha256=mt.target_sha256,
                    rel_path=mt.rel_path,
                    contract_name=mt.contract_name,
                    mutated_source=mt.mutated_source,
                ),
                self.config.task,
            )


__all__ = ["EvmInvariantTaskset"]
