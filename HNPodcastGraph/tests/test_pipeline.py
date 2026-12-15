"""Offline integration fixture. The GraphRAG components and embedded database are real."""

import asyncio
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

from hn_podcast_graph import capture, gds
from hn_podcast_graph.__main__ import main
from hn_podcast_graph.contracts import Extraction, GDSResult, GDSRun
from hn_podcast_graph.pipeline import OUTPUT, compare, verify
from hn_podcast_graph.store import RelateWriter, query
from test_extract import provider, response
from test_resolve import feed, hit, network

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
    routes["https://a.example/"] = (404, {}, "")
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


def test_corrections_and_different_metrics(services, portable, tmp_path):
    path = tmp_path / "corrected.json"
    original = tmp_path / "original.rl"
    shutil.copyfile(portable, original)
    choices = query(original, "MATCH (m:Mention {kind:'episode'}) RETURN m.id AS id")
    path.write_text(json.dumps([dict(mention_id=choices[0]["id"], hypothesis_index=1,
                                     reason="Synthetic review", stance="neutral")]))
    main(["replay", str(services.folder), "--corrections", str(path)])
    study = verify(portable)
    assert study.resolution.corrections[0].stance == "neutral" and study.headline.episodes
    digest = study.provenance.correction_digest
    assert (services.folder / "corrections" / (digest + ".json")).is_file()
    with pytest.raises(ValueError, match="evidence"):
        compare(original, portable)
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
