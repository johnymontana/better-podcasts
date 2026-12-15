import json
from collections import Counter
from pathlib import Path

import pytest
import relate
from neo4j_graphrag.experimental.pipeline import Pipeline
from pydantic import TypeAdapter

from hn_podcast_graph.contracts import (
    Capture, Correction, Extraction, GDSResult, GDSRun, Projection, Resolution, RunProvenance, stable_id,
)
from hn_podcast_graph.store import RelateWriter, build_graph, query, read_graph


FIXTURES = Path(__file__).parent / "fixtures"
pytestmark = pytest.mark.asyncio


@pytest.fixture
def inputs():
    capture = Capture.model_validate_json((FIXTURES / "capture.json").read_bytes())
    extractions = TypeAdapter(list[Extraction]).validate_json((FIXTURES / "extractions.json").read_bytes())
    resolution = Resolution.model_validate_json((FIXTURES / "resolution.json").read_bytes())
    provenance = RunProvenance(
        run_id="synthetic", capture_digest=capture.digest, model="fixture",
        prompt_digest="b" * 64, schema_digest="c" * 64, dependencies={"relate-db": "1.6.0"},
    )
    return capture, extractions, resolution, provenance


def records(graph):
    # Include every property and count identical records, ignoring database row order.
    return Counter(json.dumps(row.model_dump(), sort_keys=True)
                   for row in graph.nodes + graph.relationships)


async def test_pipeline_replay_and_move(tmp_path, inputs):
    path = tmp_path / "stage.rl"
    graph = build_graph(*inputs)
    pipeline = Pipeline()
    pipeline.add_component(RelateWriter(path), "writer")
    for _ in range(2):
        outcome = await pipeline.run({"writer": {"graph": graph.model_dump()}})
        result = outcome.result["writer"]
        assert result["status"] == "SUCCESS"
        assert result["metadata"]["statistics"] == {"node_count": 35, "relationship_count": 52}
        assert records(read_graph(path)) == records(graph)
    moved = tmp_path / "empty" / "research.rl"
    moved.parent.mkdir()
    path.rename(moved)
    assert records(read_graph(moved)) == records(graph)
    with pytest.raises(relate.OperationalError):
        query(moved, "CREATE (:Forbidden)")

    capture, extractions, resolution, _ = inputs
    mention_id = capture.mention_id(7, extractions[6].mentions[0])
    rows = query(moved, """
        MATCH (u:Contributor)-[:WROTE]->(p:Post {hn_id:$hn})-[:HAS_MENTION]->(m:Mention)
              -[c:CANDIDATE]->(e:Episode)
        MATCH (m)-[:USES_CONTEXT]->(context:Post)
        RETURN u.handle AS author, p.text AS body, m.quote AS quote, m.id AS id,
               context.hn_id AS ancestor, e.id AS target, c.hypothesis_index AS idx,
               c.confidence AS score, c.status AS status, c.headline AS headline, c.broader AS broader
        ORDER BY idx
    """, {"hn": 7})
    assert rows == [
        dict(author="Dee", body="I loved that interview!", quote="that interview", id=mention_id,
             ancestor=6, target=resolution.targets[3 + i].id, idx=i, score=score,
             status="ambiguous", headline=False, broader=False)
        for i, score in enumerate((0.55, 0.45))
    ]

    assert query(moved, """
        MATCH (u:Contributor {id:$id})-[:WROTE]->(p:Post)-[:HAS_MENTION]->(:Mention)
              -[:CANDIDATE]->(s:Show)-[e:EVIDENCED_BY]->(src:Source)
        RETURN p.hn_id AS hn, s.name AS name, e.outcome AS outcome, src.url AS url
        ORDER BY hn, name
    """, {"id": stable_id("contributor", capture.digest, "Ada")}) == [
        dict(hn=hn, name=name, outcome="verified", url=f"https://publisher.example/{name}")
        for hn in (2, 3) for name in ("A", "B")
    ]
    assert query(moved, """
        MATCH (p:Post {hn_id:6})-[:HAS_MENTION]->(m:Mention)-[:CANDIDATE]->(s:Show)
        RETURN s.name AS name, m.stance AS stance ORDER BY name
    """) == [dict(name="B", stance="critical"), dict(name="C", stance="positive")]


async def test_fresh_revision_and_unknown_authorship(tmp_path, inputs):
    path = tmp_path / "stage.rl"
    writer = RelateWriter(path)
    await writer.run(build_graph(*inputs))
    with pytest.raises(ValueError, match="fresh"):
        RelateWriter(path)

    capture, _, resolution, _ = inputs
    capture.items[-1].author = None
    resolution.targets[-1].show_id = None
    resolution.targets[-1].checks.clear()
    await writer.run(build_graph(*inputs))
    assert query(path, "MATCH (u:Contributor) RETURN count(u) AS n") == [{"n": 5}]
    assert query(path, "MATCH (:Contributor)-[:WROTE]->(p:Post) WHERE p.hn_id IN [8,9] RETURN p") == []
    assert query(path, """
        MATCH (:Post {hn_id:9})-[:REPLY_TO]->(p:Post)-[:PART_OF]->(c:Capture)
        RETURN p.hn_id AS hn, p.state AS state, p.text AS body, p.extraction_status AS status, c.id AS id
    """) == [dict(hn=8, state="deleted", body=None, status="unavailable", id=capture.digest)]
    assert query(path, "MATCH (:Show)-[:PUBLISHED]->(e:Episode) RETURN e.name AS title") == [
        {"title": "Interview part one"}
    ]
    assert query(path, "MATCH (s:Source) RETURN count(s) AS n") == [{"n": 4}]


async def test_same_target_alternatives_and_correction(tmp_path, inputs):
    _, extractions, resolution, _ = inputs
    choices = resolution.candidates[-2:]
    choices[1].target_id = choices[0].target_id
    resolution.targets.pop()
    correction = Correction(mention_id=choices[0].mention_id, hypothesis_index=1,
                            reason="Reviewed source", stance="neutral")
    resolution.corrections.append(correction)
    choices[1].status, choices[1].headline, choices[1].broader = "resolved", True, True
    extractions[6].mentions[0].hypotheses[1].reason = "It's $data }) DELETE x"
    path = tmp_path / "stage.rl"
    await RelateWriter(path).run(build_graph(*inputs))
    rows = query(path, """
        MATCH (m:Mention)-[c:CANDIDATE]->(e:Episode)
        RETURN m.stance AS original, m.correction_json AS correction, e.id AS target,
               c.name AS name, c.reason AS reason, c.headline AS headline ORDER BY c.hypothesis_index
    """)
    assert len(rows) == 2
    for row, hypothesis, choice in zip(rows, extractions[6].mentions[0].hypotheses, choices):
        assert json.loads(row["correction"]) == correction.model_dump()
        assert row["original"] == "positive" and row["target"] == choice.target_id
        assert row["name"] == hypothesis.name and row["reason"] == hypothesis.reason
        assert row["headline"] == choice.headline


async def test_failed_batch_preserves_last_stage(tmp_path, inputs, monkeypatch):
    graph = build_graph(*inputs)
    path = tmp_path / "stage.rl"
    writer = RelateWriter(path)
    await writer.run(graph)
    saved = path.read_bytes()
    original = relate.Connection.execute

    def fail_after_write(db, statement, parameters=None):
        cursor = original(db, statement, parameters)
        if "MERGE (a)-[r:CANDIDATE" in statement:
            raise RuntimeError("Synthetic failure before commit")
        return cursor

    monkeypatch.setattr(relate.Connection, "execute", fail_after_write)
    graph.nodes[0].properties["run_id"] = "retry"
    with pytest.raises(RuntimeError, match="before commit"):
        await writer.run(graph)
    assert path.read_bytes() == saved
    assert list(tmp_path.iterdir()) == [path]
    assert query(path, "MATCH (c:Capture) RETURN c.run_id AS id") == [{"id": "synthetic"}]


async def test_reject_invalid_graph_before_writing(tmp_path, inputs):
    path = tmp_path / "stage.rl"
    writer = RelateWriter(path)
    graph = build_graph(*inputs)
    graph.nodes[0].properties["id"] = "overwrite"
    with pytest.raises(ValueError, match="property"):
        await writer.run(graph)
    graph.nodes[0].properties.pop("id")
    graph.relationships[0].end_node_id = "missing"
    with pytest.raises(ValueError, match="endpoint"):
        await writer.run(graph)
    graph.relationships[0].end_node_id = inputs[0].digest
    graph.nodes[1].label = "Post) DELETE n"
    with pytest.raises(ValueError, match="label"):
        await writer.run(graph)
    assert not path.exists()


async def test_analysis_by_id_with_isolate(tmp_path, inputs):
    path = tmp_path / "stage.rl"
    writer = RelateWriter(path)
    await writer.run(build_graph(*inputs))
    projection = Projection.model_validate_json((FIXTURES / "projection.json").read_bytes())
    a, b, c = projection.show_ids
    supporters = {a: 2, b: 2, c: 1}
    support = {(a, b): [[2, 3], [4, 5]]}
    run = GDSRun(projection_digest=projection.digest(), neo4j_version="db", gds_version="plugin",
                 settings={"seed": 2}, rows=[
                     GDSResult(show_id=s, component=int(s == c), community=int(s == c), betweenness=0.0)
                     for s in (c, b, a)
                 ])
    missing = run.rows.pop()
    with pytest.raises(ValueError, match="missing"):
        writer.write_analysis(projection, run, supporters=supporters, support=support)
    run.rows.append(missing)
    writer.write_analysis(projection, run, supporters=supporters, support=support)
    assert query(path, """
        MATCH (x:Show)-[r:CO_RECOMMENDED]->(y:Show)
        RETURN x.id AS a, y.id AS b, r.weight AS w, r.jaccard AS j, r.support_json AS posts
    """) == [dict(a=a, b=b, w=2, j=1.0, posts="[[2,3],[4,5]]")]
    assert query(path, """
        MATCH (s:Show) RETURN s.id AS id, s.component AS c, s.community AS k,
                              s.betweenness AS score, s.supporters AS n ORDER BY id
    """) == [dict(id=s, c=int(s == c), k=int(s == c), score=0.0, n=supporters[s]) for s in (a, b, c)]
    assert query(path, """
        MATCH (c:Capture) RETURN c.projection_digest AS digest, c.neo4j_version AS db,
                                c.gds_version AS plugin, c.settings_json AS settings,
                                c.run_id AS run, c.dependencies_json AS deps
    """) == [dict(digest=projection.digest(), db="db", plugin="plugin", settings='{"seed":2}',
                  run="synthetic", deps='{"relate-db":"1.6.0"}')]
