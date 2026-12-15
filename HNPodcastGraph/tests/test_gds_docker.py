"""These checks require Docker and the pinned Neo4j image already on the host."""

from math import isclose

from hn_podcast_graph.contracts import Pair, Projection
from hn_podcast_graph.gds import VERSION, analyze


def partition(run, field):
    groups = {}
    for row in run.rows:
        groups.setdefault(getattr(row, field), []).append(row.show_id)
    return sorted(sorted(group) for group in groups.values())


def test_chain_and_isolate_repeat_in_independent_databases():
    projection = Projection(
        show_ids=["C", "D", "A", "B"],
        pairs=[Pair(left="B", right="C", weight=1), Pair(left="A", right="B", weight=2)],
    )
    first = analyze(projection)
    projection.show_ids.reverse()
    projection.pairs.reverse()
    second = analyze(projection)
    assert first.settings == second.settings
    for run in (first, second):
        run.validate_against(projection)
        assert run.neo4j_version == run.gds_version == VERSION
        assert partition(run, "component") == [["A", "B", "C"], ["D"]]
        assert partition(run, "community") == [["A", "B", "C"], ["D"]]
        assert {r.show_id: r.betweenness for r in run.rows} == {
            "A": 0.0, "B": 1.0, "C": 0.0, "D": 0.0,
        }
    scores = {r.show_id: r.betweenness for r in first.rows}
    tolerance = first.settings["comparison"]["betweenness"]
    assert all(isclose(r.betweenness, scores[r.show_id], **tolerance) for r in second.rows)


def test_no_edges_still_streams_real_gds_results():
    projection = Projection(show_ids=["A", "B"], pairs=[])
    run = analyze(projection)
    run.validate_against(projection)
    assert partition(run, "component") == partition(run, "community") == [["A"], ["B"]]
    assert all(row.betweenness == 0.0 for row in run.rows)
