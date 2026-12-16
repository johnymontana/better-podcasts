"""Offline integration fixture. The GraphRAG components and embedded database are real."""

import asyncio
import gzip
import json
import shutil
import subprocess
from decimal import Decimal
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock

import pytest
import relate
from pydantic import TypeAdapter

from hn_podcast_graph import _publisher, capture, gds, pipeline, resolve
from hn_podcast_graph.__main__ import main
from hn_podcast_graph.contracts import (
    Addition, Capture, Correction, Extraction, GDSResult, GDSRun, Mention, Revision,
)
from hn_podcast_graph.pipeline import OUTPUT, compare, verify
from hn_podcast_graph.store import RelateWriter, evidence_manifest, load_manifest, query, read_graph
from .support import Route, feed, guess, hit, response, responses

FIXTURES = Path(__file__).parent / "fixtures"
PAID = ["--model", "fixture-2026-01-01", "--max-usd", "1",
        "--input-usd-per-million", "1", "--output-usd-per-million", "3"]


@pytest.fixture
def services(tmp_path, provider, network, monkeypatch):
    items = json.loads((FIXTURES / "items.json").read_bytes())
    items[str(capture.ROOT)] = dict(items.pop("1"), id=capture.ROOT)
    for row in items.values():
        if row.get("parent") == 1:
            row["parent"] = capture.ROOT
    hn = Mock(side_effect=lambda client, hn_id: json.dumps(items[str(hn_id)]).encode())
    monkeypatch.setattr(capture, "_request", hn)
    results = TypeAdapter(list[Extraction]).validate_json((FIXTURES / "extractions.json").read_bytes())
    source = Capture.model_validate_json((FIXTURES / "capture.json").read_bytes())
    replies = responses(source, results)
    provider.side_effect = replies
    routes, directory, visits = network
    routes["https://a.example/"] = Route(404, {}, "")
    for index, name in enumerate("ABC", 1):
        url = f"https://publisher.example/{name}"
        directory[name.lower()] = [hit(name, index, url)]
        routes[url] = feed(name, [(f"Interview part {n}", n, url + "/" + n) for n in ("one", "two")])

    def analyze(projection):
        label = 10 * analytics.call_count
        linked = {p.left for p in projection.pairs} | {p.right for p in projection.pairs}
        return GDSRun(
            projection_digest=projection.digest(), neo4j_version=gds.VERSION,
            gds_version=gds.VERSION, settings=gds.settings_for(projection),
            rows=[GDSResult(show_id=s, component=label + (s in linked),
                            community=label + (s in linked), betweenness=0.0)
                  for s in projection.show_ids],
        )

    analytics = Mock(side_effect=analyze)
    monkeypatch.setattr(gds, "analyze", analytics)
    return SimpleNamespace(folder=tmp_path / "revision", hn=hn, replies=replies, provider=provider,
                           visits=visits, analytics=analytics, analyze=analyze)


@pytest.fixture
def portable(services):
    main(["run", str(services.folder), *PAID])
    return services.folder / OUTPUT


def test_prepared_modes(services, portable):
    directory = services.folder
    replay = pipeline._prepare(directory, "replay", None, None, None)
    assert type(replay) is pipeline._Frozen
    assert replay.manifest == json.loads((directory / "manifest.json").read_bytes())
    model, budget = replay.plan.model, replay.plan.budget
    assert pipeline._prepare(directory, "resume", model, budget, None) == replay
    reviewed = pipeline._prepare(directory, "replay", None, None, [])
    assert isinstance(reviewed, pipeline._Reviewed)
    assert reviewed.manifest == replay.manifest
    assert reviewed.review == review_for(reviewed.baseline, [])
    assert reviewed.baseline.evidence_digest == replay.manifest["evidence_digest"]

    fresh = directory.with_name("fresh")
    live = pipeline._prepare(fresh, "run", model, budget, None)
    assert isinstance(live, pipeline._Live)
    assert pipeline._prepare(fresh, "resume", model, budget, None) == live
    with pytest.raises(ValueError, match="Corrections require replay"):
        pipeline._prepare(fresh, "resume", model, budget, [])


@pytest.mark.parametrize("field, value", [
    ("root_id", float(capture.ROOT)), ("start_descendants", False), ("evidence_digest", "short"),
    ("counts_json", '{"ok":true}'), ("end_kids_json", "bad json"), ("baseline_digest", None),
    ("projection_digest", "a" * 64), ("revision_digest", "b" * 64),
])
def test_reject_invalid_manifest_before_work(portable, monkeypatch, field, value):
    path = portable.with_name("manifest.json")
    manifest = json.loads(path.read_bytes())
    manifest[field] = value
    path.write_text(json.dumps(manifest))
    monkeypatch.setattr(pipeline, "capture", lambda *a, **kw: pytest.fail("capture started"))
    monkeypatch.setattr(pipeline, "verify", lambda *a: pytest.fail("baseline opened"))
    with pytest.raises(ValueError):
        pipeline._prepare(portable.parent, "replay", None, None, [])
    with pytest.raises(ValueError):
        main(["replay", str(portable.parent)])


def test_resume_replay_and_move(services, monkeypatch, tmp_path):
    folder = services.folder
    services.provider.side_effect = [services.replies[0], asyncio.CancelledError()]
    with pytest.raises(asyncio.CancelledError):
        main(["run", str(folder), *PAID])
    assert not (folder / OUTPUT).exists() and not services.visits
    assert services.hn.call_count == 10
    with pytest.raises(ValueError, match="settings"):
        main(["resume", str(folder), *PAID, "--model", "another"])
    services.provider.side_effect = services.replies[1:]
    main(["resume", str(folder), *PAID])
    assert services.provider.await_count == 9 and services.hn.call_count == 10
    study = verify(folder / OUTPUT)
    counts = study.provenance.counts
    assert (counts["posts"], counts["ok"], counts["zero_mentions"], counts["unavailable"]) == (9, 8, 2, 1)
    assert (counts["mentions"], counts["candidates"], counts["ambiguous"]) == (9, 10, 2)
    assert counts["checks_failed"] and counts["checks_verified"]
    cost = study.provenance.cost
    assert (cost.attempts, cost.unknown_usage, cost.input_tokens, cost.output_tokens) == (9, 1, 1600, 160)
    assert cost.measured_usd == Decimal("0.00208") and cost.reserved_usd > 0
    assert len(study.gds.rows) == 3 and study.headline.projection.pairs[0].weight == 2
    assert services.analytics.call_args.args == (study.headline.projection,)
    assert folder.stat().st_mode & 0o077 == 0
    frozen = {p: p.read_bytes() for p in folder.rglob("*") if p.is_file() and p.suffix != ".rl"}
    assert b"synthetic-private-key" not in b"".join(frozen.values())
    visits = list(services.visits)
    monkeypatch.delenv("OPENAI_API_KEY")
    services.hn.side_effect = AssertionError("Unexpected live HN request")
    services.provider.side_effect = AssertionError("Unexpected model request")
    original = folder / "original.rl"
    (folder / OUTPUT).rename(original)
    for _ in range(2):
        main(["replay", str(folder)])
        main(["compare", str(original), str(folder / OUTPUT)])
    assert services.visits == visits and services.analytics.call_count == 3
    assert services.provider.await_count == 9
    assert all(p.read_bytes() == data for p, data in frozen.items())

    alone = tmp_path / "alone" / OUTPUT
    alone.parent.mkdir()
    (folder / OUTPUT).rename(alone)
    before = alone.read_bytes()
    result = subprocess.run(
        ["uv", "run", "--locked", "python", "-m", "hn_podcast_graph", "verify", str(alone)],
        check=True, capture_output=True, text=True,
    )
    assert json.loads(result.stdout)["evidence_digest"] == study.evidence_digest
    assert list(alone.parent.iterdir()) == [alone] and alone.read_bytes() == before


def test_resume_after_gds_failure_uses_sealed_inputs(services, monkeypatch):
    folder = services.folder
    services.analytics.side_effect = RuntimeError("Synthetic GDS failure")
    with pytest.raises(RuntimeError, match="GDS failure"):
        main(["run", str(folder), *PAID])
    assert (folder / "manifest.json").is_file() and not (folder / OUTPUT).exists()
    moved = folder.rename(folder.with_name("moved"))
    frozen = {p: p.read_bytes() for p in moved.rglob("*") if p.is_file()}
    services.hn.side_effect = services.provider.side_effect = AssertionError("Unexpected requests")
    monkeypatch.setattr(_publisher, "_request", lambda url: pytest.fail("publisher request"))
    monkeypatch.setattr(pipeline, "resolve_live", lambda *args: pytest.fail("live resolution"))
    services.analytics.side_effect = services.analyze
    main(["resume", str(moved), *PAID])
    study = verify(moved / OUTPUT)
    assert study.provenance.run_id == folder.name
    assert study.provenance.model == PAID[1] and study.provenance.budget.max_usd == Decimal("1")
    assert study.provenance.cost.attempts == services.provider.await_count == 8
    assert services.hn.call_count == 10 and services.analytics.call_count == 2
    assert all(p.read_bytes() == data for p, data in frozen.items())


@pytest.mark.parametrize("pattern,field,wrong", [
    ("()-[r:CO_RECOMMENDED]->()", "weight", 2.0),
    ("()-[r:CO_RECOMMENDED]->()", "jaccard", True),
    ("(r:Show)", "betweenness", 0),
])
def test_reject_equal_value_wrong_type(portable, pattern, field, wrong):
    link, = verify(portable).headline.links
    assert link.weight == 2 and link.jaccard == 1.0
    read = f"MATCH {pattern} RETURN r.{field} AS value"
    before = query(portable, read)
    assert before and all(row["value"] == wrong and type(row["value"]) is not type(wrong) for row in before)
    with relate.connect(str(portable)) as db:
        db.execute(f"MATCH {pattern} SET r.{field} = $value", {"value": wrong})
    after = query(portable, read)
    assert after == before and all(type(row["value"]) is type(wrong) for row in after)
    with pytest.raises(ValueError, match="Unexpected graph property or type"):
        verify(portable)


@pytest.mark.parametrize("field", ["weight", "jaccard", "support_json"])
def test_recommendation_readback(services, field):
    # Split Bea's posts between two people. Only Ada recommends both shows.
    request = services.hn.side_effect

    def split_author(client, hn_id):
        item = json.loads(request(client, hn_id))
        if hn_id == 5:
            item["by"] = "Fran"
        return json.dumps(item).encode()

    services.hn.side_effect = split_author
    main(["run", str(services.folder), *PAID])
    path = services.folder / OUTPUT
    link, = verify(path).headline.links
    assert link.weight == 1 and link.jaccard == 1 / 3
    support, = link.support
    assert support.left_posts == support.right_posts == [2, 3]
    changed = support.model_dump()
    changed["left_posts"] = [2, 4]
    values = {"weight": 2, "jaccard": 1.0,
              "support_json": json.dumps([changed], sort_keys=True, separators=(",", ":"))}
    with relate.connect(str(path)) as db:
        db.execute(f"MATCH ()-[r:CO_RECOMMENDED]->() SET r.{field} = $value", {"value": values[field]})
    with pytest.raises(ValueError, match="analysis differ"):
        verify(path)


def test_incomplete_retrieval_and_failed_extraction(services):
    folder = services.folder
    services.hn.side_effect = ValueError("synthetic retrieval failure")
    with pytest.raises(ValueError, match="incomplete capture"):
        main(["run", str(folder), *PAID])
    services.provider.assert_not_awaited()
    with pytest.raises(ValueError, match="manifest"):
        main(["replay", str(folder)])
    folder = folder.with_name("failed-extraction")
    services.hn.side_effect = lambda client, hn_id: json.dumps(dict(id=hn_id, title="test")).encode()
    services.provider.side_effect = [response(raw="{}")]
    with pytest.raises(ValueError, match="invalid_response"):
        main(["run", str(folder), *PAID])
    assert not (folder / OUTPUT).exists()
    services.analytics.assert_not_called()


def test_reject_unconfigured_run(services, monkeypatch):
    with pytest.raises(SystemExit):
        main(["run", str(services.folder), "--model", "test"])
    with pytest.raises(SystemExit):
        main(["run", str(services.folder), *PAID[2:]])
    monkeypatch.delenv("OPENAI_API_KEY")
    with pytest.raises(SystemExit):
        main(["run", str(services.folder), *PAID])
    assert not services.folder.exists()


def test_missing_metrics_preserve_prior(services, portable):
    prior = portable.read_bytes()
    args = ["replay", str(portable.parent)]

    def missing(projection):
        result = services.analyze(projection)
        result.rows.pop()
        return result

    services.analytics.side_effect = missing
    with pytest.raises(ValueError, match="missing"):
        main(args)
    assert portable.read_bytes() == prior


def test_corrupt_reference_preserves_prior(portable, monkeypatch):
    prior = portable.read_bytes()
    write = RelateWriter.write_analysis

    def corrupt(writer, *args, **kwargs):
        write(writer, *args, **kwargs)
        with relate.connect(str(writer.path)) as db:
            db.execute("MATCH (p:Post {hn_id:2})-[r:REPLY_TO]->() DELETE r")

    monkeypatch.setattr(RelateWriter, "write_analysis", corrupt)
    with pytest.raises(ValueError, match="references"):
        main(["replay", str(portable.parent)])
    assert portable.read_bytes() == prior


def test_missing_frozen_input_preserves_prior(services, portable):
    prior = portable.read_bytes()
    (portable.parent / "capture/items/2.json").unlink()
    with pytest.raises(ValueError, match="missing frozen"):
        main(["replay", str(portable.parent)])
    assert portable.read_bytes() == prior
    assert services.analytics.call_count == 1


def test_sealed_choices_survive_direct_edits_and_replay(services, monkeypatch):
    folder = services.folder
    # Interrupt before resolution to create a historical binding with a saved choice.
    interrupted = Mock(side_effect=asyncio.CancelledError())
    with monkeypatch.context() as patch:
        patch.setattr(pipeline, "resolve_live", interrupted)
        with pytest.raises(asyncio.CancelledError):
            main(["run", str(folder), *PAID])
    thread, results, directory = interrupted.call_args.args
    mention = next(e for e in results if e.hn_id == 2).mentions[0]
    choice = Correction(mention_id=thread.mention_id(2, mention), hypothesis_index=0,
                        reason="Original review", stance="neutral")
    original = resolve.resolve_live(thread, results, directory, corrections=[choice])
    main(["resume", str(folder), *PAID])
    binding = folder / "resolve/revision.json"
    export = folder / OUTPUT
    frozen = {p: p.read_bytes() for p in (binding, folder / "manifest.json", export)}
    baseline = verify(export)
    assert baseline.resolution.corrections == [choice]
    replacement = choice.model_copy(update={"hypothesis_index": None})
    for changes in ([replacement], []):
        with pytest.raises(ValueError, match="sealed"):
            resolve.resolve_live(thread, results, directory, corrections=changes)
        assert all(p.read_bytes() == data for p, data in frozen.items())
    assert resolve.resolve_original(thread, results, directory) == original
    main(["replay", str(folder)])
    assert verify(export).evidence_digest == baseline.evidence_digest
    assert binding.read_bytes() == frozen[binding]
    binding.write_text(json.dumps(dict(json.loads(frozen[binding]), corrections=[])))
    with pytest.raises(ValueError, match="manifest"):
        resolve.resolve_original(thread, results, directory)


@pytest.mark.parametrize("empty", [False, True])
def test_legacy_corrections_match_verified_revision(services, portable, tmp_path, empty):
    folder = services.folder
    baseline = verify(portable)
    frozen = {p: p.read_bytes() for p in (portable, folder / "manifest.json", folder / "resolve/revision.json")}
    review = review_for(baseline, [])
    if not empty:
        mention = next(e for e in baseline.extractions if e.hn_id == 2).mentions[0]
        review.corrections.append(Correction(mention_id=baseline.capture.mention_id(2, mention),
                                             hypothesis_index=None, reason="Exclude original"))
    path = tmp_path / "review.json"
    args = ["replay", str(folder), "--corrections", str(path)]
    path.write_text(json.dumps(review.model_dump()["corrections"]))
    main(args)
    export = folder / "revisions" / review.digest() / OUTPUT
    assert export.with_name("review.json").read_bytes() == review.canonical()
    legacy = export.rename(tmp_path / "legacy.rl")
    path.write_bytes(review.canonical())
    main(args)
    compare(legacy, export)
    assert verify(export).resolution.corrections == review.corrections
    assert all(p.read_bytes() == data for p, data in frozen.items())


def test_replay_original_after_corrections(services, portable, tmp_path):
    path = tmp_path / "corrected.json"
    original = tmp_path / "original.rl"
    shutil.copyfile(portable, original)
    choices = query(original, "MATCH (m:Mention {kind:'episode'}) RETURN m.id AS id")
    path.write_text(json.dumps([dict(mention_id=choices[0]["id"], hypothesis_index=1,
                                     reason="Synthetic review", stance="neutral")]))
    main(["replay", str(services.folder), "--corrections", str(path)])
    revised, = services.folder.glob("revisions/*/" + OUTPUT)
    study = verify(revised)
    assert study.resolution.corrections[0].stance == "neutral" and study.headline.episodes
    assert revised.parent.name == study.provenance.revision_digest
    assert (revised.parent / "review.json").is_file()
    with pytest.raises(ValueError, match="evidence"):
        compare(original, revised)
    assert original.read_bytes() == portable.read_bytes()
    main(["replay", str(services.folder)])
    compare(original, portable)


@pytest.mark.parametrize("field, value", [("community", 42), ("betweenness", 1.0)])
def test_compare_different_metrics(portable, tmp_path, field, value):
    changed = tmp_path / "changed.rl"
    shutil.copyfile(portable, changed)
    with relate.connect(str(changed)) as db:
        db.execute(f"MATCH (s:Show) SET s.{field} = $value", {"value": value})
    with pytest.raises(ValueError, match=field):
        compare(portable, changed)


def review_for(study, additions):
    return Revision(capture_digest=study.capture.digest, normalization=study.capture.normalization,
                    baseline_digest=study.evidence_digest, additions=additions)


@pytest.fixture
def missed_review(services, tmp_path, monkeypatch):
    text = "A, Interview part one, Missing, Unknown"
    request = services.hn.side_effect

    def missed(client, hn_id):
        item = json.loads(request(client, hn_id))
        if hn_id == 9:
            item["text"] = text
        return json.dumps(item).encode()

    services.hn.side_effect = missed
    folder = services.folder
    main(["run", str(folder), *PAID])
    baseline = verify(folder / OUTPUT)
    frozen = {p: p.read_bytes() for p in folder.rglob("*") if p.is_file()}

    def add(name, hint=None):
        start = text.index(name)
        mention = Mention(start=start, end=start + len(name), quote=name, stance="positive",
                          kind="episode" if hint else "show", context_ids=[capture.ROOT],
                          hypotheses=[guess(name, show=hint)])
        return Addition(hn_id=9, mention=mention, reason="Reviewer found omitted reference")

    review = review_for(baseline, [add("A"), add("Interview part one", "A"),
                                   add("Missing", "A"), add("Unknown", "Uncached")])
    missing = baseline.capture.mention_id(9, review.additions[-1].mention)
    review.corrections.append(Correction(mention_id=missing, hypothesis_index=0,
                                         reason="Cannot supply publisher evidence"))
    original = next(e for e in baseline.extractions if e.hn_id == 2).mentions[0]
    review.corrections.append(Correction(mention_id=baseline.capture.mention_id(2, original),
                                         hypothesis_index=None, reason="Exclude original"))
    path = tmp_path / "review.json"
    path.write_text(review.model_dump_json())
    monkeypatch.delenv("OPENAI_API_KEY")
    services.hn.side_effect = services.provider.side_effect = AssertionError("Unexpected requests")
    monkeypatch.setattr(_publisher, "_request", lambda url: pytest.fail("publisher request"))
    match = Mock(wraps=resolve._match)
    monkeypatch.setattr(resolve, "_match", match)
    export = folder / "revisions" / review.digest() / OUTPUT
    return SimpleNamespace(
        folder=folder, baseline=baseline, review=review, frozen=frozen, match=match,
        args=["replay", str(folder), "--corrections", str(path)], export=export,
        saved=export.with_name("review.json"),
    )


def test_recover_empty_post_after_resolver_drift(missed_review, monkeypatch):
    case = missed_review
    baseline, review = case.baseline, case.review
    supported = resolve._supported_name
    monkeypatch.setattr(resolve, "_supported_name",
                        lambda m, t, c: t.name != "C" and supported(m, t, c))
    with pytest.raises(ValueError, match="manifest"):
        main(["replay", str(case.folder)])
    assert case.match.call_count == 1
    main(case.args)
    assert case.match.call_count == 2
    assert case.saved.read_bytes() == review.canonical()
    assert all(p.read_bytes() == old for p, old in case.frozen.items())
    study = verify(case.export)
    assert study.extractions == baseline.extractions and study.provenance.cost == baseline.provenance.cost
    assert study.provenance.baseline_digest == baseline.evidence_digest
    assert study.provenance.revision_digest == review.digest()
    assert study.provenance.counts["zero_mentions"] == baseline.provenance.counts["zero_mentions"]
    assert study.provenance.counts["additions"] == 4
    effective = study.resolution.effective(study.extractions)
    assert len(next(r for r in effective if r.hn_id == 9).mentions) == 4
    assert not next(r for r in study.extractions if r.hn_id == 9).mentions
    assert len(study.headline.episodes) == 1
    assert study.headline.episodes[0].sources[0].hn_id == 9
    assert len(study.headline.shows) < len(baseline.headline.shows)
    rows = query(case.export, '''
        MATCH (:Post {hn_id:9})-[:HAS_MENTION]->(m:Mention)-[c:CANDIDATE]->(t)
        RETURN m.quote AS quote, m.addition_reason AS reason, c.status AS status,
               c.headline AS headline, c.broader AS broader, c.support_note AS note ORDER BY quote
    ''')
    assert [r["quote"] for r in rows] == ["A", "Interview part one", "Missing", "Unknown"]
    assert all(r["reason"] == review.additions[0].reason for r in rows)
    assert all(r["headline"] and r["broader"] for r in rows[:2])
    assert all(not r["broader"] and r["status"] == "provisional" and r["note"] for r in rows[2:])
    assert all(c.status == "rejected" for c in study.resolution.candidates
               if c.mention_id == review.corrections[-1].mention_id)


def test_replay_moved_reviewed_export(missed_review, tmp_path):
    case = missed_review
    main(case.args)
    moved = tmp_path / "alone" / OUTPUT
    moved.parent.mkdir()
    case.export.rename(moved)
    data = moved.read_bytes()
    study = verify(moved)
    assert study.provenance.revision_digest == case.review.digest()
    reviewed = evidence_manifest(read_graph(moved))
    assert reviewed["revision_digest"] == case.review.digest()
    assert reviewed["baseline_digest"] == case.baseline.evidence_digest
    manifest = tmp_path / "reviewed.json"
    manifest.write_text(json.dumps(reviewed))
    assert load_manifest(manifest) == reviewed
    assert moved.read_bytes() == data and list(moved.parent.iterdir()) == [moved]
    main(["replay", str(case.folder), "--corrections", str(case.saved)])
    compare(moved, case.export)
    assert case.match.call_count == 2
    assert all(p.read_bytes() == old for p, old in case.frozen.items())


def test_failed_review_preserves_prior(missed_review, services):
    case = missed_review
    main(case.args)
    prior = case.export.read_bytes()
    services.analytics.side_effect = RuntimeError("Synthetic GDS failure")
    with pytest.raises(RuntimeError, match="GDS failure"):
        main(["replay", str(case.folder), "--corrections", str(case.saved)])
    assert case.export.read_bytes() == prior
    assert all(p.read_bytes() == old for p, old in case.frozen.items())


def test_reject_changed_addition_digest(missed_review):
    main(missed_review.args)
    with relate.connect(str(missed_review.export)) as db:
        db.execute("MATCH (m:Mention {quote:'Unknown'}) SET m.addition_reason = 'changed'")
    with pytest.raises(ValueError, match="digest"):
        verify(missed_review.export)


def assert_review_rejected(services, portable, path, match=None):
    prior = portable.read_bytes()
    with pytest.raises(ValueError, match=match):
        main(["replay", str(services.folder), "--corrections", str(path)])
    assert portable.read_bytes() == prior
    assert services.analytics.call_count == 1
    assert not (services.folder / "revisions").exists()


@pytest.mark.parametrize("field", ["capture_digest", "normalization", "baseline_digest"])
def test_reject_stale_review(services, portable, tmp_path, field):
    path = tmp_path / "review.json"
    review = review_for(verify(portable), [])
    path.write_text(review.model_copy(update={field: "0" * 64}).model_dump_json())
    assert_review_rejected(services, portable, path, match="Stale")


@pytest.fixture
def baseline_review(portable, tmp_path):
    path = tmp_path / "review.json"
    path.write_bytes(review_for(verify(portable), []).canonical())
    return path


def test_reject_tampered_manifest(services, portable, baseline_review):
    path = portable.with_name("manifest.json")
    manifest = json.loads(path.read_bytes())
    manifest["evidence_digest"] = "0" * 64
    path.write_text(json.dumps(manifest))
    assert_review_rejected(services, portable, baseline_review, match="manifest")


@pytest.mark.parametrize("missing", ["evidence_digest", "cost_json"])
def test_reject_incomplete_manifest(services, portable, baseline_review, missing, monkeypatch):
    path = portable.with_name("manifest.json")
    manifest = json.loads(path.read_bytes())
    del manifest[missing]
    path.write_text(json.dumps(manifest))
    monkeypatch.setattr(pipeline, "verify", lambda *a: pytest.fail("baseline opened"))
    assert_review_rejected(services, portable, baseline_review)


def test_reject_tampered_binding(services, portable, baseline_review):
    saved = services.folder / "resolve/revision.json"
    bad = dict(json.loads(saved.read_bytes()), corrections=[
        dict(mention_id="foreign", hypothesis_index=1, reason="Invalid saved change")
    ])
    saved.write_text(json.dumps(bad))
    assert_review_rejected(services, portable, baseline_review)


def test_reject_tampered_observation(services, portable, baseline_review):
    observation = next((services.folder / "resolve").glob("*.json.gz"))
    source = json.loads(gzip.decompress(observation.read_bytes()))
    source["retrieved_at"] = "2021-01-01T00:00:00Z"
    observation.write_bytes(gzip.compress(json.dumps(source).encode()))
    assert_review_rejected(services, portable, baseline_review)


def test_reject_missing_baseline_observation(services, portable, baseline_review):
    next((services.folder / "resolve").glob("*.json.gz")).unlink()
    assert_review_rejected(services, portable, baseline_review)
