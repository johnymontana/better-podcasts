"""One private revision from HN to a standalone, read-only-verifiable research graph."""

import hashlib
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
from .capture import NORMALIZATION, ROOT, SOURCE, capture, save_checkpoint
from .contracts import (
    Budget, Capture, Correction, Extraction, GDSResult, GDSRun, Resolution, Revision, RunProvenance,
    validate_extractions,
)
from .extract import PROMPT_DIGEST, SCHEMA_DIGEST, extract, read_cost
from .measures import Measures, measure
from .resolve import resolve
from .store import RelateWriter, add_analysis, build_graph, canonical, evidence, read_graph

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


def _choices(resolution: Resolution) -> bytes:
    rows = [c.model_dump() for c in sorted(resolution.corrections, key=lambda c: c.mention_id)]
    return json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()


def _metadata(graph: Neo4jGraph) -> dict:
    root, = (node for node in graph.nodes if node.label == "Capture")
    return root.properties


def _read_metrics(graph: Neo4jGraph) -> GDSRun:
    props = _metadata(graph)
    rows = []
    for node in sorted(graph.nodes, key=lambda n: n.id):
        if node.label == "Show" and "supporters" in node.properties:
            rows.append(GDSResult(show_id=node.id, component=node.properties["component"],
                                  community=node.properties["community"],
                                  betweenness=node.properties["betweenness"]))
    return GDSRun(projection_digest=props["projection_digest"], neo4j_version=props["neo4j_version"],
                  gds_version=props["gds_version"], settings=json.loads(props["settings_json"]), rows=rows)


def verify(path: Path) -> Study:
    """Open only this file read-only. Rebuild all source and derived records except GDS scores."""
    graph = read_graph(path)
    try:
        thread, results, resolution, provenance = evidence(graph)
        metrics = _read_metrics(graph)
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
            or provenance.correction_digest != hashlib.sha256(_choices(resolution)).hexdigest()):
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
    return Study(thread, results, resolution, provenance, _metadata(expected)["evidence_digest"],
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
        if study.evidence_digest != _metadata(graph)["evidence_digest"] or study.gds != metrics:
            raise ValueError("Reopened export differs from this revision")
        isolated.replace(destination)
    return destination


async def run(directory: Path, *, mode: str, model: str | None = None, budget: Budget | None = None,
              corrections: list[Correction] | Revision | None = None) -> Path:
    """Capture once per run directory. Once sealed, only frozen inputs are allowed."""
    plan_path, manifest = directory / "plan.json", directory / "manifest.json"
    if mode not in ("run", "resume", "replay") or (corrections is not None and mode != "replay"):
        raise ValueError("Use run, resume or replay. Corrections require replay.")
    frozen = manifest.is_file()
    if mode == "replay" and not frozen:
        raise ValueError("Missing frozen manifest. Resume the interrupted run first.")
    saved = {} if mode == "run" else json.loads(plan_path.read_bytes())
    if mode == "replay":
        model = saved["model"]
        budget = Budget.model_validate_json(json.dumps(saved["budget"]))
    if not model or not model.strip() or not budget:
        raise ValueError("Supply a model, total USD cap and input and output token prices")
    plan = dict(model=model, budget=budget.model_dump(mode="json"), prompt_digest=PROMPT_DIGEST,
                schema_digest=SCHEMA_DIGEST, normalization=NORMALIZATION,
                dependencies={"python": platform.python_version(), **{p: version(p) for p in PACKAGES}})
    if mode == "run":
        directory.mkdir(parents=True, mode=0o700)
        plan["run_id"] = directory.name
        save_checkpoint(plan_path, json.dumps(plan, indent=2).encode())
    else:
        plan["run_id"] = saved["run_id"]
        if saved != plan:
            raise ValueError("Run settings changed. Restore the original settings or start a new run.")

    thread = capture(directory, replay=frozen)
    if any(item.state == "failed" for item in thread.items):
        raise ValueError("Incomplete retrieval")
    results = await extract(thread, directory, model=model, budget=budget, replay=frozen)
    validate_extractions(thread, results)
    failures = Counter(e.error for e in results if e.status == "failed")
    if failures:
        raise ValueError(f"Incomplete extraction {dict(failures)}")
    cost = read_cost(directory, budget)

    def assemble(resolved, review=None):
        provenance = RunProvenance(
            run_id=plan["run_id"], model=model, budget=budget, cost=cost,
            prompt_digest=PROMPT_DIGEST, schema_digest=SCHEMA_DIGEST,
            dependencies=plan["dependencies"], capture_digest=thread.digest,
            counts=_counts(results, resolved),
            baseline_digest=review.baseline_digest if review else None,
            revision_digest=review.digest() if review else None,
            correction_digest=hashlib.sha256(_choices(resolved)).hexdigest(),
        )
        return build_graph(thread, results, resolved, provenance)

    review = baseline = None
    if corrections is not None:
        # Authenticate the stored decisions against the inputs, without asking
        # today's resolver to reproduce an older algorithm's decisions.
        baseline = verify(directory / OUTPUT)
        original = _metadata(assemble(baseline.resolution))
        if original != json.loads(manifest.read_bytes()) or original["evidence_digest"] != baseline.evidence_digest:
            raise ValueError("Frozen inputs or manifest differ from baseline")
        review = corrections if isinstance(corrections, Revision) else Revision(
            capture_digest=thread.digest, normalization=thread.normalization,
            baseline_digest=baseline.evidence_digest, corrections=corrections,
        )
        if review.baseline_digest != baseline.evidence_digest:
            raise ValueError("Stale baseline digest")

    resolution = resolve(thread, results, directory, replay=frozen, corrections=review,
                         baseline=baseline.resolution if baseline else None)
    graph = assemble(resolution, review)
    # Freeze before Docker startup so an interrupted analysis costs no extra requests.
    if review:
        directory = directory / "revisions" / review.digest()
        directory.mkdir(parents=True, exist_ok=True, mode=0o700)
        save_checkpoint(directory / "review.json", review.canonical())
    elif frozen:
        if _metadata(graph) != json.loads(manifest.read_bytes()):
            raise ValueError("Frozen evidence differs from the run manifest")
    else:
        save_checkpoint(manifest, json.dumps(_metadata(graph), indent=2).encode())
    return await _publish(directory, graph)
