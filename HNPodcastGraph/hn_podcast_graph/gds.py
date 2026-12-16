"""Stream show metrics from a fresh, disposable local Neo4j GDS database."""

import os
import re
import secrets
import subprocess
import time
from collections.abc import Iterator
from contextlib import contextmanager

from neo4j import GraphDatabase, Session
from neo4j.exceptions import ServiceUnavailable

from .contracts import GDSResult, GDSRun, Projection


VERSION = "2026.10.2"
IMAGE = (
    f"neo4j:{VERSION}-community@sha256:"
    "eedb3acecd599df040cc3eef195f7b2bc723876b12dbef87de470989a3104bf0"
)
# Bundled GDS, no image downloads during replay, no host volumes or fixed ports.
DOCKER_RUN = (
    "run", "--detach", "--rm", "--pull=never", "--publish", "127.0.0.1::7687",
    "--env", "NEO4J_AUTH",
    "--env", 'NEO4J_PLUGINS=["graph-data-science"]',
    "--env", "NEO4J_dbms_security_procedures_unrestricted=gds.*",
    "--env", "NEO4J_server_http_enabled=false",
    "--env", "NEO4J_dbms_usage__report_enabled=false",
    "--env", "NEO4J_server_memory_heap_initial__size=512m",
    "--env", "NEO4J_server_memory_heap_max__size=512m",
    "--env", "NEO4J_server_memory_pagecache_size=128m",
    IMAGE,
)


def _docker(*args: str, env: dict[str, str] | None = None) -> str:
    return subprocess.check_output(["docker", *args], text=True, env=env).strip()


@contextmanager
def _database() -> Iterator[Session]:
    password = secrets.token_hex(20)
    cid = _docker(*DOCKER_RUN, env={**os.environ, "NEO4J_AUTH": f"neo4j/{password}"})
    if not re.fullmatch("[0-9a-f]{64}", cid):
        raise RuntimeError("Expected a full Docker container ID")
    try:
        address = _docker("port", cid, "7687/tcp")
        if not re.fullmatch(r"127\.0\.0\.1:[0-9]+", address):
            raise RuntimeError("Expected a loopback-only Bolt port")
        with GraphDatabase.driver(
            f"bolt://{address}", auth=("neo4j", password),
            connection_timeout=3, max_transaction_retry_time=0,
        ) as driver:
            for attempt in range(70):
                try:
                    driver.verify_connectivity()
                    break
                except ServiceUnavailable:
                    if attempt == 69:
                        raise
                    time.sleep(1)
            with driver.session(database="neo4j") as session:
                yield session
    finally:
        _docker("stop", "-t", "20", cid)


def _stream(session: Session, ids: list[str], algorithm: str, column: str, config: dict) -> dict:
    # Procedure and column names are fixed by the three calls below.
    result = session.run(
        f"CALL gds.{algorithm}.stream('hn', $config) YIELD nodeId, {column} "
        f"RETURN gds.util.asNode(nodeId).id AS id, {column} AS value",
        config=config,
    )
    values = {}
    for row in result:
        if row["id"] in values:
            raise ValueError(f"Duplicate show ID from {algorithm}")
        values[row["id"]] = row["value"]
    if values.keys() != set(ids):
        raise ValueError(f"Missing or unexpected show ID from {algorithm}")
    return values


def settings_for(projection: Projection) -> dict:
    """Expected GDS provenance for the given headline graph."""
    relationship = {"orientation": "UNDIRECTED"}
    leiden = {"concurrency": 1, "randomSeed": 19}
    if projection.pairs:
        relationship["properties"] = "weight"
        leiden["relationshipWeightProperty"] = "weight"
    else:
        # A fresh edgeless DB has no relationship type or weight property.
        relationship["type"] = "*"
    return {
        "image": IMAGE,
        "relationships": {"CO_RECOMMENDED": relationship},
        "projection": {"readConcurrency": 1},
        "wcc": {"concurrency": 1},
        "leiden": leiden,
        "betweenness": {"concurrency": 1, "samplingSize": len(projection.show_ids), "samplingSeed": 19},
        "comparison": {
            "projection": "Exact show IDs, pairs and weights",
            "partitions": "Equal sets of show ID sets, ignoring numeric labels",
            "betweenness": {"rel_tol": 1e-9, "abs_tol": 1e-12},
        },
    }


def analyze(projection: Projection) -> GDSRun:
    """Compute WCC, weighted Leiden and exact unweighted betweenness by stable ID."""
    # Snapshot and revalidate the mutable lists before exporting any data.
    projection = Projection.model_validate(projection.model_dump())
    ids = sorted(projection.show_ids)
    if not ids:
        raise ValueError("GDS requires at least one show")
    pairs = sorted([p.left, p.right, p.weight] for p in projection.pairs)
    settings = settings_for(projection)

    with _database() as session:
        versions = session.run(
            "CALL dbms.components() YIELD versions, edition WITH versions, edition "
            "WHERE edition = 'community' RETURN versions[0] AS neo4j, gds.version() AS gds"
        ).single(strict=True)
        if versions["neo4j"] != VERSION or versions["gds"] != VERSION:
            raise RuntimeError(f"Expected Neo4j Community and GDS {VERSION}")
        if session.run("MATCH (s) RETURN count(s) AS n").single(strict=True)["n"]:
            raise RuntimeError("Expected an empty Neo4j database")

        session.run(
            "UNWIND $ids AS id WITH id ORDER BY id CREATE (:Show {id: id})", ids=ids
        ).consume()
        session.run(
            "UNWIND $pairs AS p WITH p ORDER BY p[0], p[1] "
            "MATCH (s:Show {id: p[0]}), (t:Show {id: p[1]}) "
            "CREATE (s)-[:CO_RECOMMENDED {weight: p[2]}]->(t)", pairs=pairs,
        ).consume()
        try:
            counts = session.run(
                "CALL gds.graph.project('hn', 'Show', $relationships, $config) "
                "YIELD nodeCount, relationshipCount RETURN nodeCount, relationshipCount",
                relationships=settings["relationships"], config=settings["projection"],
            ).single(strict=True)
            # UNDIRECTED exposes two traversals for each pair stored once.
            if counts["nodeCount"] != len(ids) or counts["relationshipCount"] != 2 * len(pairs):
                raise ValueError("Unexpected GDS projection counts")

            components = _stream(session, ids, "wcc", "componentId", settings["wcc"])
            communities = _stream(session, ids, "leiden", "communityId", settings["leiden"])
            scores = _stream(session, ids, "betweenness", "score", settings["betweenness"])
        finally:
            session.run("CALL gds.graph.drop('hn', false) YIELD graphName RETURN graphName").consume()

    run = GDSRun(
        projection_digest=projection.digest(), neo4j_version=versions["neo4j"],
        gds_version=versions["gds"], settings=settings,
        rows=[GDSResult(show_id=s, component=components[s], community=communities[s],
                        betweenness=scores[s]) for s in ids],
    )
    run.validate_against(projection)
    return run
