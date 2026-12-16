from types import SimpleNamespace
from unittest.mock import MagicMock, call

import pytest
from neo4j.exceptions import ServiceUnavailable

from hn_podcast_graph import gds
from hn_podcast_graph.contracts import Pair, Projection


CID = "a" * 64
ADDRESS = "127.0.0.1:52200"
STOP = call("stop", "-t", "20", CID)


@pytest.fixture
def projection():
    return Projection(show_ids=["C", "B", "A"], pairs=[Pair(left="A", right="B", weight=2)])


@pytest.fixture
def db(monkeypatch):
    docker = MagicMock(side_effect=[CID, ADDRESS, CID])
    monkeypatch.setattr(gds, "_docker", docker)
    driver = MagicMock()
    connect = MagicMock()
    connect.return_value.__enter__.return_value = driver
    monkeypatch.setattr(gds.GraphDatabase, "driver", connect)
    monkeypatch.setattr(gds.time, "sleep", MagicMock())
    session = driver.session.return_value.__enter__.return_value

    def result(**fields):
        record = MagicMock()
        record.single.return_value = fields
        return record

    replies = {
        "CALL dbms.components": result(neo4j=gds.VERSION, gds=gds.VERSION),
        "MATCH (s)": result(n=0),
        "UNWIND": MagicMock(),
        "CALL gds.graph.project": result(nodeCount=3, relationshipCount=2),
        "CALL gds.wcc": [{"id": "C", "value": 9}, {"id": "A", "value": 2}, {"id": "B", "value": 2}],
        "CALL gds.leiden": [{"id": "B", "value": 5}, {"id": "C", "value": 3}, {"id": "A", "value": 5}],
        "CALL gds.betweenness": [{"id": s, "value": 0.0} for s in "ABC"],
        "CALL gds.graph.drop": MagicMock(),
    }

    def run(query, **params):
        return next(value for prefix, value in replies.items() if query.startswith(prefix))

    session.run.side_effect = run
    return SimpleNamespace(docker=docker, driver=driver, connect=connect, session=session, replies=replies)


def test_exports_only_sorted_ids_and_weighted_pairs(db, projection):
    db.driver.verify_connectivity.side_effect = [ServiceUnavailable("starting"), None]
    run = gds.analyze(projection)
    assert db.driver.verify_connectivity.call_count == 2
    assert db.connect.call_args.args == (f"bolt://{ADDRESS}",)
    start, port, stop = db.docker.call_args_list
    assert port == call("port", CID, "7687/tcp") and stop == STOP
    assert "127.0.0.1::7687" in start.args and "--rm" in start.args
    assert start.args[-1] == gds.IMAGE
    assert start.kwargs["env"]["NEO4J_AUTH"] == "neo4j/" + db.connect.call_args.kwargs["auth"][1]
    assert start.kwargs["env"]["NEO4J_AUTH"] not in str(start.args)

    assert [c.kwargs for c in db.session.run.call_args_list if c.kwargs] == [
        {"ids": ["A", "B", "C"]},
        {"pairs": [["A", "B", 2]]},
        {"relationships": {"CO_RECOMMENDED": {"orientation": "UNDIRECTED", "properties": "weight"}},
         "config": {"readConcurrency": 1}},
        {"config": {"concurrency": 1}},
        {"config": {"concurrency": 1, "randomSeed": 19, "relationshipWeightProperty": "weight"}},
        {"config": {"concurrency": 1, "samplingSeed": 19, "samplingSize": 3}},
    ]
    assert run.projection_digest == projection.digest()
    assert [(r.show_id, r.component, r.community) for r in run.rows] == [
        ("A", 2, 5), ("B", 2, 5), ("C", 9, 3),
    ]
    assert run.settings["comparison"]["betweenness"] == {"rel_tol": 1e-9, "abs_tol": 1e-12}
    db.replies["CALL gds.graph.drop"].consume.assert_called_once()


@pytest.mark.parametrize("stream", ["wcc", "leiden", "betweenness"])
@pytest.mark.parametrize("mutate", [
    pytest.param(lambda rows: rows.append(rows[0]), id="duplicate"),
    pytest.param(lambda rows: rows.pop(), id="missing"),
    pytest.param(lambda rows: rows[0].update(id="foreign"), id="foreign"),
])
def test_reject_incomplete_streams_and_clean_up(db, projection, stream, mutate):
    mutate(db.replies[f"CALL gds.{stream}"])
    with pytest.raises(ValueError, match="show ID"):
        gds.analyze(projection)
    db.replies["CALL gds.graph.drop"].consume.assert_called_once()
    db.driver.session.return_value.__exit__.assert_called_once()
    db.connect.return_value.__exit__.assert_called_once()
    assert db.docker.call_args == STOP


@pytest.mark.parametrize("bad", [float("nan"), float("inf"), -1.0])
def test_invalid_scores(db, projection, bad):
    db.replies["CALL gds.betweenness"][0]["value"] = bad
    with pytest.raises(ValueError, match="betweenness"):
        gds.analyze(projection)
    assert db.docker.call_args == STOP


def test_projection_count_mismatch(db, projection):
    db.replies["CALL gds.graph.project"].single.return_value["relationshipCount"] = 4
    with pytest.raises(ValueError, match="projection counts"):
        gds.analyze(projection)
    db.replies["CALL gds.graph.drop"].consume.assert_called_once()
    assert db.docker.call_args == STOP


def test_no_connection_to_nonlocal_endpoint(db, projection):
    db.docker.side_effect = [CID, "0.0.0.0:7687", CID]
    with pytest.raises(RuntimeError, match="loopback"):
        gds.analyze(projection)
    db.connect.assert_not_called()
    assert db.docker.call_args == STOP


def test_failed_startup(db, projection):
    db.driver.verify_connectivity.side_effect = ServiceUnavailable("unavailable")
    with pytest.raises(ServiceUnavailable):
        gds.analyze(projection)
    db.driver.session.assert_not_called()
    assert db.docker.call_args == STOP


@pytest.mark.parametrize("key", ["neo4j", "gds"])
def test_wrong_version(db, projection, key):
    db.replies["CALL dbms.components"].single.return_value[key] = "old"
    with pytest.raises(RuntimeError, match="Expected Neo4j"):
        gds.analyze(projection)
    db.session.run.assert_called_once()
    assert db.docker.call_args == STOP


def test_empty_or_mutated_input_never_starts_database(db, projection):
    with pytest.raises(ValueError, match="at least one"):
        gds.analyze(Projection(show_ids=[], pairs=[]))
    projection.pairs.append(projection.pairs[0])
    with pytest.raises(ValueError, match="duplicate"):
        gds.analyze(projection)
    db.docker.assert_not_called()


def test_isolate_only_input_uses_all_streams(db, projection):
    projection.pairs.clear()
    db.replies["CALL gds.graph.project"].single.return_value["relationshipCount"] = 0
    for stream in ("wcc", "leiden"):
        db.replies[f"CALL gds.{stream}"] = [{"id": s, "value": i} for i, s in enumerate("ABC")]
    run = gds.analyze(projection)
    assert len({r.community for r in run.rows}) == len({r.component for r in run.rows}) == 3
    assert "relationshipWeightProperty" not in run.settings["leiden"]
    assert run.settings["betweenness"]["samplingSize"] == 3
