"""Build the research graph, stage a closed Relate file and read it offline."""

import hashlib
import json
from collections import defaultdict
from itertools import batched
from pathlib import Path
from tempfile import TemporaryDirectory
from typing import NotRequired, TypedDict

import relate
from neo4j_graphrag.components.kg_writer import KGWriter, KGWriterModel
from neo4j_graphrag.components.types import (
    LexicalGraphConfig, Neo4jGraph, Neo4jNode, Neo4jRelationship,
)
from pydantic import AwareDatetime, NonNegativeInt, PositiveInt, TypeAdapter, validate_call, with_config

from .contracts import (
    EDGE_PROPERTIES, NODE_PROPERTIES, PATTERNS, Budget, Capture, Cost, Digest, Extraction, GDSResult,
    GDSRun, Hypothesis, Item, Mention, Record, Resolution, RunProvenance, Text, stable_id, validate_extractions,
)
from .measures import Measures


def _json(value) -> str:
    return json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False)


def _edge(start, kind, end, **properties) -> Neo4jRelationship:
    return Neo4jRelationship(start_node_id=start, type=kind, end_node_id=end, properties=properties)


def _capture_node(graph: Neo4jGraph) -> Neo4jNode:
    root, = (n for n in graph.nodes if n.label == "Capture")
    return root


@with_config(Record.model_config)
class EvidenceManifest(TypedDict):
    """Capture properties before GDS. Preserve the exact serialized strings for equality."""
    source: Text
    root_id: PositiveInt
    started_at: Text
    ended_at: Text
    normalization: Text
    start_descendants: NotRequired[NonNegativeInt]
    end_descendants: NotRequired[NonNegativeInt]
    end_kids_json: NotRequired[Text]
    run_id: Text
    model: Text
    prompt_digest: Digest
    schema_digest: Digest
    correction_digest: NotRequired[Digest]
    baseline_digest: NotRequired[Digest]
    revision_digest: NotRequired[Digest]
    counts_json: Text
    cost_json: NotRequired[Text]
    budget_json: NotRequired[Text]
    dependencies_json: Text
    evidence_digest: Digest


_manifest = TypeAdapter(EvidenceManifest)


def evidence_manifest(graph: Neo4jGraph) -> EvidenceManifest:
    """Serialize the frozen evidence fields independently of any later GDS analysis."""
    props = _capture_node(graph).properties
    return _manifest.validate_python({k: props[k] for k in EvidenceManifest.__annotations__ if k in props})


def load_manifest(path: Path) -> EvidenceManifest:
    """A sealed run requires complete provenance, unlike an intermediate graph."""
    manifest = _manifest.validate_json(path.read_bytes())
    if not {"end_kids_json", "correction_digest", "cost_json", "budget_json"} <= manifest.keys():
        raise ValueError("Incomplete frozen manifest")
    if ("baseline_digest" in manifest) != ("revision_digest" in manifest):
        raise ValueError("Incomplete review provenance in frozen manifest")
    for key in ("started_at", "ended_at"):
        TypeAdapter(AwareDatetime).validate_json(_json(manifest[key]), strict=True)
    TypeAdapter(list[PositiveInt]).validate_json(manifest["end_kids_json"], strict=True)
    TypeAdapter(dict[Text, NonNegativeInt]).validate_json(manifest["counts_json"], strict=True)
    TypeAdapter(dict[Text, Text]).validate_json(manifest["dependencies_json"], strict=True)
    Cost.model_validate_json(manifest["cost_json"])
    Budget.model_validate_json(manifest["budget_json"])
    return manifest


def build_graph(
    capture: Capture, extractions: list[Extraction], resolution: Resolution, provenance: RunProvenance,
) -> Neo4jGraph:
    """Map one checked capture to GraphRAG without resolving or pruning alternatives."""
    extractions = resolution.effective(extractions)
    mentions = validate_extractions(capture, extractions)
    resolution.validate_against(mentions)
    if provenance.capture_digest != capture.digest:
        raise ValueError("Run provenance refers to another capture")
    nodes = {}
    edges = []

    def node(label, key, **fields):
        props = {k: v for k, v in fields.items() if v is not None}
        record = Neo4jNode(label=label, id=key, properties=props)
        if nodes.setdefault(key, record) != record:
            raise ValueError("Conflicting node identity")

    node("Capture", capture.digest,
         **capture.model_dump(mode="json", exclude={"digest", "items", "end_kids"}),
         end_kids_json=_json(capture.end_kids) if capture.end_kids is not None else None,
         **provenance.model_dump(exclude={"capture_digest", "budget", "dependencies", "cost", "counts"}),
         counts_json=_json(provenance.counts),
         cost_json=_json(provenance.cost.model_dump(mode="json")) if provenance.cost else None,
         budget_json=_json(provenance.budget.model_dump(mode="json")) if provenance.budget else None,
         dependencies_json=_json(provenance.dependencies))

    results = {e.hn_id: e for e in extractions}
    additions = {capture.mention_id(a.hn_id, a.mention): a.reason for a in resolution.additions}
    corrections = {c.mention_id: _json(c.model_dump()) for c in resolution.corrections}
    for item in capture.items:
        post = capture.post_id(item.hn_id)
        result = results[item.hn_id]
        available = item.state == "available"
        node("Post", post, **item.model_dump(mode="json", exclude={"author", "text", "links"}),
             text=item.text if available else None,
             links_json=_json([link.model_dump() for link in item.links]) if available else None,
             extraction_status=result.status, extraction_error=result.error)
        edges.append(_edge(post, "PART_OF", capture.digest))
        if item.parent_id is not None:
            edges.append(_edge(post, "REPLY_TO", capture.post_id(item.parent_id)))
        if available and item.author:
            author = stable_id("contributor", capture.digest, item.author)
            node("Contributor", author, handle=item.author)
            edges.append(_edge(author, "WROTE", post))

        for mention in result.mentions:
            key = capture.mention_id(item.hn_id, mention)
            node("Mention", key, **mention.model_dump(exclude={"context_ids", "hypotheses"}),
                 normalization=capture.normalization, correction_json=corrections.get(key),
                 addition_reason=additions.get(key))
            edges.append(_edge(post, "HAS_MENTION", key))
            for ancestor in mention.context_ids:
                edges.append(_edge(key, "USES_CONTEXT", capture.post_id(ancestor)))

    for target in resolution.targets:
        node("Show" if target.kind == "show" else "Episode", target.id, name=target.name)
        if target.show_id is not None:
            edges.append(_edge(target.show_id, "PUBLISHED", target.id))
        for check in target.checks:
            observed = check.retrieved_at.isoformat()
            source = stable_id("source", check.url, observed, check.digest or "")
            node("Source", source, url=check.url, retrieved_at=observed, digest=check.digest)
            edges.append(_edge(target.id, "EVIDENCED_BY", source,
                               outcome=check.outcome, reason=check.reason))

    for candidate in resolution.candidates:
        original = mentions[candidate.mention_id].hypotheses[candidate.hypothesis_index]
        edges.append(_edge(candidate.mention_id, "CANDIDATE", candidate.target_id,
                           **original.model_dump(exclude_none=True),
                           **candidate.model_dump(exclude={"mention_id", "target_id"}, exclude_none=True)))
    graph = Neo4jGraph(nodes=list(nodes.values()), relationships=edges)
    # Seal the source records independently of storage order and GDS labels.
    records = [[row.model_dump() for row in rows] for rows in canonical(graph)]
    nodes[capture.digest].properties["evidence_digest"] = hashlib.sha256(_json(records).encode()).hexdigest()
    return graph


def query(path: Path, statement: str, parameters: dict | None = None) -> list[dict]:
    """Run a parameterized query against a closed file, including a moved export."""
    with relate.connect(str(path), read_only=True) as db:
        return db.execute(statement, parameters or {}).data()


def read_graph(path: Path) -> Neo4jGraph:
    """Recover all properties and directed relationships by logical ID."""
    with relate.connect(str(path), read_only=True) as db:
        nodes = db.execute("MATCH (n) RETURN labels(n)[0] AS label, properties(n) AS props").data()
        edges = db.execute(
            "MATCH (a)-[r]->(b) RETURN a.id AS src, type(r) AS kind, b.id AS dst, properties(r) AS props"
        ).data()
    for node in nodes:
        if node["label"] not in NODE_PROPERTIES or "id" not in node["props"]:
            raise ValueError("Unexpected node label or ID type")
        _check_properties(node["props"], {"id": "STRING", **NODE_PROPERTIES[node["label"]]})
    for edge in edges:
        if edge["kind"] not in EDGE_PROPERTIES:
            raise ValueError("Unexpected relationship type")
        _check_properties(edge["props"], EDGE_PROPERTIES[edge["kind"]])
    return Neo4jGraph(
        nodes=[Neo4jNode(id=n["props"].pop("id"), label=n["label"], properties=n["props"])
               for n in nodes],
        relationships=[_edge(r["src"], r["kind"], r["dst"], **r["props"]) for r in edges],
    )


def canonical(graph: Neo4jGraph) -> tuple[list, list]:
    nodes = sorted(graph.nodes, key=lambda n: n.id)
    edges = sorted(graph.relationships, key=lambda r: (
        r.start_node_id, r.type, r.end_node_id, r.properties.get("hypothesis_index", -1),
    ))
    return nodes, edges


def _check_properties(properties, schema, embeddings=None):
    types = {str: "STRING", int: "INTEGER", float: "FLOAT", bool: "BOOLEAN"}
    if embeddings or any(
        key not in schema or types.get(type(value)) != schema[key]
        for key, value in properties.items()
    ):
        raise ValueError("Unexpected graph property or type")


def _write_batches(db: relate.Connection, statement: str, rows: list[dict]) -> None:
    # One statement per transaction. Closing the connection rolls back any open batch.
    for batch in batched(rows, 256):
        if db.execute(statement, {"rows": list(batch)}).single().n != len(batch):
            raise ValueError("Incomplete Relate batch")
        db.commit()


class RelateWriter(KGWriter):
    """Own a fresh staging path. The pipeline publishes only after all checks pass."""

    def __init__(self, path: Path):
        if path.suffix != ".rl" or path.exists() or path.is_symlink():
            raise ValueError("Expected a fresh staging .rl path")
        self.path = path

    @validate_call
    async def run(
        self, graph: Neo4jGraph, lexical_graph_config: LexicalGraphConfig = LexicalGraphConfig(),
    ) -> KGWriterModel:
        """Write one complete revision. Exceptions propagate to the GraphRAG pipeline."""
        self._stage(graph)
        return KGWriterModel(status="SUCCESS", metadata={"statistics": {
            "node_count": len(graph.nodes), "relationship_count": len(graph.relationships),
        }})

    def _stage(self, graph: Neo4jGraph) -> None:
        labels = {n.id: n.label for n in graph.nodes}
        if len(labels) != len(graph.nodes) or list(labels.values()).count("Capture") != 1:
            raise ValueError("Expected unique IDs and one capture")
        nodes = defaultdict(list)
        edges = defaultdict(list)
        for n in graph.nodes:
            if n.label not in NODE_PROPERTIES:
                raise ValueError("Unexpected node label")
            _check_properties(n.properties, NODE_PROPERTIES[n.label], n.embedding_properties)
            nodes[n.label].append({"id": n.id, "props": n.properties})
        for r in graph.relationships:
            pattern = labels.get(r.start_node_id), r.type, labels.get(r.end_node_id)
            if pattern not in PATTERNS:
                raise ValueError("Missing endpoint or unexpected relationship pattern")
            _check_properties(r.properties, EDGE_PROPERTIES[r.type], r.embedding_properties)
            edges[pattern].append({"a": r.start_node_id, "b": r.end_node_id, "props": r.properties})

        # A failure in any batch leaves the previous stage intact. Only allowlisted
        # identifiers enter the Cypher text, including in the index definitions.
        with TemporaryDirectory(dir=self.path.parent) as directory:
            stage = Path(directory) / "stage.rl"
            with relate.connect(str(stage)) as db:
                db.autocommit = False
                for label, rows in nodes.items():
                    db.execute(f"CREATE INDEX FOR (n:{label}) ON (n.id)")
                    db.commit()
                    _write_batches(db, f"UNWIND $rows AS row MERGE (n:{label} {{id:row.id}}) "
                                       "SET n += row.props RETURN count(n) AS n", rows)
                for (src, kind, dst), rows in edges.items():
                    key = " {hypothesis_index:row.props.hypothesis_index}" if kind == "CANDIDATE" else ""
                    _write_batches(db, f"UNWIND $rows AS row MATCH (a:{src} {{id:row.a}}),"
                                       f"(b:{dst} {{id:row.b}}) MERGE (a)-[r:{kind}{key}]->(b) "
                                       "SET r += row.props RETURN count(r) AS n", rows)

            if canonical(read_graph(stage)) != canonical(graph):
                raise ValueError("Closed Relate file differs from the input graph")
            stage.replace(self.path)

    def write_analysis(self, headline: Measures, gds_run: GDSRun) -> None:
        """Add the headline projection, pair audit paths and streamed scores by show ID."""
        graph = read_graph(self.path)
        add_analysis(graph, headline, gds_run)
        self._stage(graph)


def add_analysis(graph: Neo4jGraph, headline: Measures, gds_run: GDSRun) -> None:
    """Attach the same derived records during writing and independent read-back."""
    gds_run.validate_against(headline.projection)
    supporters = headline.supporters
    shows = {n.id: n for n in graph.nodes if n.label == "Show"}
    capture = _capture_node(graph)
    if "projection_digest" in capture.properties:
        raise ValueError("Start from fresh evidence for a new analysis")
    capture.properties.update(
        projection_digest=gds_run.projection_digest, neo4j_version=gds_run.neo4j_version,
        gds_version=gds_run.gds_version, settings_json=_json(gds_run.settings),
    )
    for row in gds_run.rows:
        if row.show_id not in shows or supporters[row.show_id] < 0:
            raise ValueError("Unknown show or negative support")
        shows[row.show_id].properties.update(
            supporters=supporters[row.show_id], **row.model_dump(exclude={"show_id"}),
        )
    for link in headline.links:
        if link.weight > min(supporters[link.left], supporters[link.right]):
            raise ValueError("Pair weight exceeds show support")
        graph.relationships.append(_edge(
            link.left, "CO_RECOMMENDED", link.right, weight=link.weight, jaccard=link.jaccard,
            support_json=_json([row.model_dump(mode="json") for row in link.support]),
        ))


def read_metrics(graph: Neo4jGraph) -> GDSRun:
    props = _capture_node(graph).properties
    rows = []
    for node in sorted(graph.nodes, key=lambda n: n.id):
        if node.label == "Show" and "supporters" in node.properties:
            rows.append(GDSResult(show_id=node.id, component=node.properties["component"],
                                  community=node.properties["community"],
                                  betweenness=node.properties["betweenness"]))
    return GDSRun(projection_digest=props["projection_digest"], neo4j_version=props["neo4j_version"],
                  gds_version=props["gds_version"], settings=json.loads(props["settings_json"]), rows=rows)


def evidence(graph: Neo4jGraph) -> tuple[Capture, list[Extraction], Resolution, RunProvenance]:
    """Recover the inputs to measure() from the portable graph, without a run directory."""
    nodes = {n.id: n for n in graph.nodes}
    outgoing = defaultdict(list)
    authors, parents = {}, {}
    for edge in graph.relationships:
        src, dst = edge.start_node_id, edge.end_node_id
        outgoing[src, edge.type].append(edge)
        if edge.type == "WROTE":
            authors[dst] = nodes[src].properties["handle"]
        if edge.type == "PUBLISHED":
            parents[dst] = src

    def fields(props, model):
        return {k: v for k, v in props.items() if k in model.model_fields}

    def references(post):
        mentions = []
        for edge in outgoing[post, "HAS_MENTION"]:
            key = edge.end_node_id
            props = nodes[key].properties
            if "correction_json" in props:
                corrections.append(json.loads(props["correction_json"]))
            hypotheses = []
            for choice in sorted(outgoing[key, "CANDIDATE"],
                                 key=lambda c: c.properties["hypothesis_index"]):
                hypotheses.append(fields(choice.properties, Hypothesis))
                candidates.append(dict(
                    mention_id=key, target_id=choice.end_node_id,
                    support_note=choice.properties.get("support_note"),
                    **{k: choice.properties[k] for k in ("hypothesis_index", "status", "headline", "broader")},
                ))
            context = [nodes[r.end_node_id].properties["hn_id"] for r in outgoing[key, "USES_CONTEXT"]]
            mention = Mention(**fields(props, Mention), context_ids=sorted(context), hypotheses=hypotheses)
            if "addition_reason" in props:
                additions.append(dict(hn_id=nodes[post].properties["hn_id"], mention=mention.model_dump(),
                                      reason=props["addition_reason"]))
            else:
                mentions.append(mention)
        return sorted(mentions, key=lambda m: (m.start, m.end, m.kind))

    additions = []
    items, results, targets, candidates, corrections = [], [], [], [], []
    for node in sorted(nodes.values(), key=lambda n: n.id):
        props = node.properties
        if node.label == "Post":
            item = fields(props, Item)
            item.setdefault("parent_id", None)
            item.update(author=authors.get(node.id), links=json.loads(props.get("links_json", "[]")))
            items.append(item)
            results.append(Extraction(hn_id=item["hn_id"], status=props["extraction_status"],
                                      mentions=references(node.id)))
        elif node.label in ("Show", "Episode"):
            checks = []
            for edge in outgoing[node.id, "EVIDENCED_BY"]:
                source = nodes[edge.end_node_id].properties
                checks.append({"digest": None, **source, **edge.properties})
            targets.append(dict(id=node.id, kind=node.label.lower(), name=props["name"],
                                show_id=parents.get(node.id), checks=sorted(checks, key=lambda c: c["url"])))

    root = _capture_node(graph)
    props = root.properties
    capture = {"start_descendants": None, "end_descendants": None, **fields(props, Capture),
               "digest": root.id, "items": items, "end_kids": json.loads(props["end_kids_json"])}
    provenance = dict(fields(props, RunProvenance), capture_digest=root.id)
    for name in ("budget", "cost", "counts", "dependencies"):
        provenance[name] = json.loads(props[name + "_json"])
    resolution = dict(targets=targets, candidates=candidates, corrections=corrections, additions=additions)
    return (Capture.model_validate_json(_json(capture)), results,
            Resolution.model_validate_json(_json(resolution)), RunProvenance.model_validate_json(_json(provenance)))
