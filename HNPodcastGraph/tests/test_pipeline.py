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
from hn_podcast_graph.contracts import Addition, Correction, Extraction, GDSResult, GDSRun, Mention, Revision
from hn_podcast_graph.pipeline import OUTPUT, compare, verify
from hn_podcast_graph.store import RelateWriter, query
from test_extract import provider, response
from test_resolve import Route, feed, guess, hit, network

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
    replies = [
        response(*(m.model_dump(exclude={"start", "end"}) | {"occurrence": 0} for m in e.mentions))
        for e in results if e.status == "ok"
    ]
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


def test_missing_metrics_corrupt_reference_and_frozen_inputs_preserve_prior(services, portable, monkeypatch):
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
    services.analytics.side_effect = services.analyze
    write = RelateWriter.write_analysis

    def corrupt(writer, *args, **kwargs):
        write(writer, *args, **kwargs)
        with relate.connect(str(writer.path)) as db:
            db.execute("MATCH (p:Post {hn_id:2})-[r:REPLY_TO]->() DELETE r")

    monkeypatch.setattr(RelateWriter, "write_analysis", corrupt)
    with pytest.raises(ValueError, match="references"):
        main(args)
    assert portable.read_bytes() == prior
    (portable.parent / "capture/items/2.json").unlink()
    with pytest.raises(ValueError, match="missing frozen"):
        main(args)
    assert portable.read_bytes() == prior


def test_sealed_choices_survive_direct_edits_and_replay(services, monkeypatch):
    folder = services.folder
    # Interrupt before resolution to create a historical binding with a saved choice.
    interrupted = Mock(side_effect=asyncio.CancelledError())
    with monkeypatch.context() as patch:
        patch.setattr(pipeline, "resolve", interrupted)
        with pytest.raises(asyncio.CancelledError):
            main(["run", str(folder), *PAID])
    thread, results, directory = interrupted.call_args.args
    mention = next(e for e in results if e.hn_id == 2).mentions[0]
    choice = Correction(mention_id=thread.mention_id(2, mention), hypothesis_index=0,
                        reason="Original review", stance="neutral")
    original = resolve.resolve(thread, results, directory, corrections=[choice])
    main(["resume", str(folder), *PAID])
    binding = folder / "resolve/revision.json"
    export = folder / OUTPUT
    frozen = {p: p.read_bytes() for p in (binding, folder / "manifest.json", export)}
    baseline = verify(export)
    assert baseline.resolution.corrections == [choice]
    replacement = choice.model_copy(update={"hypothesis_index": None})
    for changes in ([replacement], []):
        with pytest.raises(ValueError, match="sealed"):
            resolve.resolve(thread, results, directory, corrections=changes)
        assert all(p.read_bytes() == data for p, data in frozen.items())
    assert resolve.resolve(thread, results, directory) == original
    main(["replay", str(folder)])
    assert verify(export).evidence_digest == baseline.evidence_digest
    assert binding.read_bytes() == frozen[binding]
    binding.write_text(json.dumps(dict(json.loads(frozen[binding]), corrections=[])))
    with pytest.raises(ValueError, match="manifest"):
        resolve.resolve(thread, results, directory)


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


def test_corrections_and_different_metrics(services, portable, tmp_path):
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
    with relate.connect(str(portable)) as db:
        db.execute("MATCH (s:Show) SET s.community = 42")
    with pytest.raises(ValueError, match="community"):
        compare(original, portable)
    shutil.copyfile(original, portable)
    with relate.connect(str(portable)) as db:
        db.execute("MATCH (s:Show) SET s.betweenness = 1.0")
    with pytest.raises(ValueError, match="betweenness"):
        compare(original, portable)


def review_for(study, additions):
    return Revision(capture_digest=study.capture.digest, normalization=study.capture.normalization,
                    baseline_digest=study.evidence_digest, additions=additions)


def test_recover_empty_post_and_replay_changed_resolver(services, tmp_path, monkeypatch):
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
    # Simulate attribution drift since the baseline was published.
    supported = resolve._supported_name
    monkeypatch.setattr(resolve, "_supported_name",
                        lambda m, t, c: t.name != "C" and supported(m, t, c))
    with pytest.raises(ValueError, match="manifest"):
        main(["replay", str(folder)])
    match = Mock(wraps=resolve._match)
    monkeypatch.setattr(resolve, "_match", match)
    args = ["replay", str(folder), "--corrections"]
    main([*args, str(path)])
    assert match.call_count == 1
    export = folder / "revisions" / review.digest() / OUTPUT
    saved = export.with_name("review.json")
    assert saved.read_bytes() == review.canonical()
    moved = tmp_path / "alone" / OUTPUT
    moved.parent.mkdir()
    export.rename(moved)
    data = moved.read_bytes()
    study = verify(moved)
    assert moved.read_bytes() == data and list(moved.parent.iterdir()) == [moved]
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
    rows = query(moved, '''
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

    main([*args, str(saved)])
    compare(moved, export)
    assert match.call_count == 2
    prior = export.read_bytes()
    services.analytics.side_effect = RuntimeError("Synthetic GDS failure")
    with pytest.raises(RuntimeError, match="GDS failure"):
        main([*args, str(saved)])
    assert export.read_bytes() == prior
    assert all(p.read_bytes() == old for p, old in frozen.items())
    with relate.connect(str(moved)) as db:
        db.execute("MATCH (m:Mention {quote:'Unknown'}) SET m.addition_reason = 'changed'")
    with pytest.raises(ValueError, match="digest"):
        verify(moved)


def test_reject_tampered_baseline_and_stale_review(services, portable, tmp_path):
    baseline = verify(portable)
    prior = portable.read_bytes()
    folder = services.folder
    path = tmp_path / "review.json"
    args = ["replay", str(folder), "--corrections", str(path)]
    review = review_for(baseline, [])
    for field in ("capture_digest", "normalization", "baseline_digest"):
        path.write_text(review.model_copy(update={field: "0" * 64}).model_dump_json())
        with pytest.raises(ValueError, match="Stale"):
            main(args)
    path.write_bytes(review.canonical())
    manifest = folder / "manifest.json"
    saved = folder / "resolve/revision.json"
    observation = next((folder / "resolve").glob("*.json.gz"))
    source = json.loads(gzip.decompress(observation.read_bytes()))
    source["retrieved_at"] = "2021-01-01T00:00:00Z"
    bad = dict(json.loads(saved.read_bytes()), corrections=[
        dict(mention_id="foreign", hypothesis_index=1, reason="Invalid saved change")
    ])
    for target, replacement in [
        (manifest, b"{}"), (saved, json.dumps(bad).encode()),
        (observation, gzip.compress(json.dumps(source).encode())), (observation, None),
    ]:
        before = target.read_bytes()
        if replacement is None:
            target.unlink()
        else:
            target.write_bytes(replacement)
        with pytest.raises(ValueError):
            main(args)
        target.write_bytes(before)
    assert portable.read_bytes() == prior
    assert services.analytics.call_count == 1
    assert not (folder / "revisions").exists()
