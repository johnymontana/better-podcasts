"""One private revision from HN to a standalone, read-only-verifiable research graph."""

import json
import math
import platform
from collections import Counter, defaultdict
from dataclasses import dataclass
from importlib.metadata import version
from pathlib import Path
from tempfile import TemporaryDirectory

from neo4j_graphrag.components.types import Neo4jGraph
from neo4j_graphrag.experimental.pipeline import Pipeline

from . import gds
from .capture import NORMALIZATION, ROOT, SOURCE, capture
from .contracts import (
    Budget, Capture, Correction, Cost, Digest, Extraction, GDSRun, Record, Resolution, Revision,
    RunProvenance, Text, validate_extractions,
)
from .extract import PROMPT_DIGEST, SCHEMA_DIGEST, extract, read_cost
from .measures import Measures, measure
from .persistence import save_checkpoint
from .resolve import correction_digest, resolve_live, resolve_original, resolve_reviewed
from .store import (
    EvidenceManifest, RelateWriter, add_analysis, build_graph, canonical, evidence, evidence_manifest,
    load_manifest, read_graph, read_metrics,
)

OUTPUT = "hn-podcasts-2026.rl"
PACKAGES = ("beautifulsoup4", "defusedxml", "httpx", "neo4j", "neo4j-graphrag", "openai",
            "pydantic", "relate-db")


@dataclass
class Study:
    capture: Capture
    extractions: list[Extraction]
    resolution: Resolution
    provenance: RunProvenance
    evidence_digest: str
    headline: Measures
    gds: GDSRun


def _counts(results: list[Extraction], resolution: Resolution) -> dict[str, int]:
    statuses = Counter(e.status for e in results)
    candidates = Counter(c.status for c in resolution.candidates)
    checks = Counter(c.outcome for t in resolution.targets for c in t.checks)
    return {
        "posts": len(results), "ok": statuses["ok"], "unavailable": statuses["unavailable"],
        "failed": statuses["failed"],
        "zero_mentions": sum(e.status == "ok" and not e.mentions for e in results),
        "mentions": sum(len(e.mentions) for e in results) + len(resolution.additions),
        **({"additions": len(resolution.additions)} if resolution.additions else {}),
        "candidates": len(resolution.candidates),
        "corrections": len(resolution.corrections),
        "headline": sum(c.headline for c in resolution.candidates),
        "broader": sum(c.broader for c in resolution.candidates),
        **{s: candidates[s] for s in ("resolved", "ambiguous", "provisional", "rejected")},
        **{f"checks_{s}": checks[s] for s in ("verified", "inconclusive", "failed")},
    }


def verify(path: Path) -> Study:
    """Open only this file read-only. Rebuild all source and derived records except GDS scores."""
    graph = read_graph(path)
    try:
        thread, results, resolution, provenance = evidence(graph)
        metrics = read_metrics(graph)
    except KeyError as error:
        raise ValueError("Missing graph property or reference") from error

    cost, budget = provenance.cost, provenance.budget
    if (thread.root_id != ROOT or thread.source != SOURCE.format(ROOT)
            or thread.normalization != NORMALIZATION or thread.end_kids is None
            or not any(i.hn_id == ROOT and i.state == "available" for i in thread.items)
            or not set(thread.end_kids) <= {i.hn_id for i in thread.items if i.parent_id == ROOT}):
        raise ValueError("Incomplete or inconsistent HN capture")
    if (provenance.prompt_digest != PROMPT_DIGEST or provenance.schema_digest != SCHEMA_DIGEST
            or set(provenance.dependencies) != {"python", *PACKAGES}
            or not cost or not budget or cost.unknown_usage > cost.attempts
            or cost.measured_usd + cost.reserved_usd > budget.max_usd
            or provenance.counts != _counts(results, resolution)
            or provenance.correction_digest != correction_digest(resolution.corrections)):
        raise ValueError("Incomplete or inconsistent evidence provenance")
    if provenance.baseline_digest:
        review = Revision(capture_digest=thread.digest, normalization=thread.normalization,
                          baseline_digest=provenance.baseline_digest, additions=resolution.additions,
                          corrections=resolution.corrections)
        if review.digest() != provenance.revision_digest:
            raise ValueError("Review digest mismatch")
    elif provenance.revision_digest or resolution.additions:
        raise ValueError("Missing revision provenance")
    headline = measure(thread, results, resolution)
    projection = headline.projection
    if (not projection.show_ids or metrics.neo4j_version != gds.VERSION
            or metrics.gds_version != gds.VERSION or metrics.settings != gds.settings_for(projection)):
        raise ValueError("Incomplete or inconsistent GDS provenance")
    expected = build_graph(thread, results, resolution, provenance)
    add_analysis(expected, headline, metrics)
    if canonical(graph) != canonical(expected):
        raise ValueError("Graph records, references or analysis differ from verified evidence")
    return Study(thread, results, resolution, provenance, evidence_manifest(expected)["evidence_digest"],
                 headline, metrics)


def compare(first: Path, second: Path) -> None:
    """Require equal logical evidence, projection, partitions and per-ID scores."""
    a, b = verify(first), verify(second)
    if a.evidence_digest != b.evidence_digest or a.headline.projection != b.headline.projection:
        raise ValueError("Different evidence or projection")

    def groups(run, field):
        members = defaultdict(set)
        for row in run.rows:
            members[getattr(row, field)].add(row.show_id)
        return {frozenset(ids) for ids in members.values()}

    for field in ("component", "community"):
        if groups(a.gds, field) != groups(b.gds, field):
            raise ValueError(f"Different {field} partitions")
    scores = {r.show_id: r.betweenness for r in a.gds.rows}
    tolerance = a.gds.settings["comparison"]["betweenness"]
    if any(not math.isclose(scores[r.show_id], r.betweenness, **tolerance) for r in b.gds.rows):
        raise ValueError("Different betweenness")


async def _publish(directory: Path, graph: Neo4jGraph) -> Path:
    destination = directory / OUTPUT
    with TemporaryDirectory(dir=directory) as folder:
        writer = RelateWriter(Path(folder) / OUTPUT)
        pipeline = Pipeline()
        pipeline.add_component(writer, "writer")
        response = await pipeline.run({"writer": {"graph": graph.model_dump()}})
        if response.result["writer"]["status"] != "SUCCESS":
            raise RuntimeError("GraphRAG evidence writer failed")

        # Derive the projection from closed Relate records, including all isolates.
        thread, results, resolution, _ = evidence(read_graph(writer.path))
        headline = measure(thread, results, resolution)
        metrics = gds.analyze(headline.projection)
        writer.write_analysis(headline, metrics)

        isolated = Path(folder) / "isolated" / OUTPUT
        isolated.parent.mkdir()
        writer.path.rename(isolated)
        study = verify(isolated)
        if study.evidence_digest != evidence_manifest(graph)["evidence_digest"] or study.gds != metrics:
            raise ValueError("Reopened export differs from this revision")
        isolated.replace(destination)
    return destination


class _Plan(Record):
    model: Text
    budget: Budget
    prompt_digest: Digest
    schema_digest: Digest
    normalization: Text
    dependencies: dict[Text, Text]
    run_id: Text


def _make_plan(run_id: str, model: str | None, budget: Budget | None) -> _Plan:
    if not model or not model.strip() or not budget:
        raise ValueError("Supply a model, total USD cap and input and output token prices")
    return _Plan(
        run_id=run_id, model=model, budget=budget, prompt_digest=PROMPT_DIGEST,
        schema_digest=SCHEMA_DIGEST, normalization=NORMALIZATION,
        dependencies={"python": platform.python_version(), **{p: version(p) for p in PACKAGES}},
    )


def _load_plan(path: Path, model: str | None, budget: Budget | None, *, replay: bool) -> _Plan:
    data = path.read_bytes()
    saved = _Plan.model_validate_json(data)
    if replay:
        model, budget = saved.model, saved.budget
    expected = _make_plan(saved.run_id, model, budget)
    # Compare the recorded JSON values, including the exact decimal price strings.
    if json.loads(data) != expected.model_dump(mode="json"):
        raise ValueError("Run settings changed. Restore the original settings or start a new run.")
    return saved


@dataclass(frozen=True)
class _Live:
    plan: _Plan


@dataclass(frozen=True)
class _Frozen:
    plan: _Plan
    manifest: EvidenceManifest


@dataclass(frozen=True)
class _Reviewed(_Frozen):
    review: Revision
    baseline: Study


type _PreparedRun = _Live | _Frozen | _Reviewed


def _prepare(directory: Path, mode: str, model: str | None, budget: Budget | None,
             corrections: list[Correction] | Revision | None) -> _PreparedRun:
    replay = mode == "replay"
    if not replay and (mode not in ("run", "resume") or corrections is not None):
        raise ValueError("Use run, resume or replay. Corrections require replay.")
    path = directory / "plan.json"
    if mode == "run":
        plan = _make_plan(directory.name, model, budget)
        directory.mkdir(parents=True, mode=0o700)
        save_checkpoint(path, plan.model_dump_json(indent=2).encode())
        return _Live(plan)

    seal = directory / "manifest.json"
    frozen = seal.is_file()
    if replay and not frozen:
        raise ValueError("Missing frozen manifest. Resume the interrupted run first.")
    plan = _load_plan(path, model, budget, replay=replay)
    if not frozen:
        return _Live(plan)

    manifest = load_manifest(seal)
    if "revision_digest" in manifest:
        raise ValueError("Expected the original frozen manifest")
    if corrections is None:
        return _Frozen(plan, manifest)

    baseline = verify(directory / OUTPUT)
    review = corrections if isinstance(corrections, Revision) else Revision(
        capture_digest=baseline.capture.digest, normalization=baseline.capture.normalization,
        baseline_digest=baseline.evidence_digest, corrections=corrections,
    )
    if review.baseline_digest != baseline.evidence_digest:
        raise ValueError("Stale baseline digest")
    return _Reviewed(plan, manifest, review, baseline)


def _seal(directory: Path, prepared: _PreparedRun, thread: Capture, results: list[Extraction],
          cost: Cost) -> tuple[Path, Neo4jGraph]:
    plan = prepared.plan

    def assemble(resolved: Resolution, review: Revision | None = None) -> Neo4jGraph:
        provenance = RunProvenance(
            **plan.model_dump(exclude={"normalization"}),
            cost=cost, capture_digest=thread.digest, counts=_counts(results, resolved),
            baseline_digest=review.baseline_digest if review else None,
            revision_digest=review.digest() if review else None,
            correction_digest=correction_digest(resolved.corrections),
        )
        return build_graph(thread, results, resolved, provenance)

    if isinstance(prepared, _Reviewed):
        # Authenticate original decisions before applying today's matching algorithm.
        review, baseline = prepared.review, prepared.baseline
        original = evidence_manifest(assemble(baseline.resolution))
        if original != prepared.manifest or original["evidence_digest"] != baseline.evidence_digest:
            raise ValueError("Frozen inputs or manifest differ from baseline")
        resolved = resolve_reviewed(thread, results, directory, review=review, baseline=baseline.resolution)
        graph = assemble(resolved, review)
        target = directory / "revisions" / review.digest()
        target.mkdir(parents=True, exist_ok=True, mode=0o700)
        save_checkpoint(target / "review.json", review.canonical())
        return target, graph
    if isinstance(prepared, _Frozen):
        graph = assemble(resolve_original(thread, results, directory))
        if evidence_manifest(graph) != prepared.manifest:
            raise ValueError("Frozen evidence differs from the run manifest")
    else:
        graph = assemble(resolve_live(thread, results, directory))
        save_checkpoint(directory / "manifest.json", json.dumps(evidence_manifest(graph), indent=2).encode())
    return directory, graph


async def run(directory: Path, *, mode: str, model: str | None = None, budget: Budget | None = None,
              corrections: list[Correction] | Revision | None = None) -> Path:
    """Capture once per run directory. Once sealed, only frozen inputs are allowed."""
    prepared = _prepare(directory, mode, model, budget, corrections)
    plan = prepared.plan
    replay = isinstance(prepared, _Frozen)
    thread = capture(directory, replay=replay)
    if any(item.state == "failed" for item in thread.items):
        raise ValueError("Incomplete retrieval")
    results = await extract(thread, directory, model=plan.model, budget=plan.budget, replay=replay)
    validate_extractions(thread, results)
    failures = Counter(e.error for e in results if e.status == "failed")
    if failures:
        raise ValueError(f"Incomplete extraction {dict(failures)}")

    # Freeze before Docker startup so an interrupted analysis costs no extra requests.
    target, graph = _seal(directory, prepared, thread, results, read_cost(directory, plan.budget))
    return await _publish(target, graph)
