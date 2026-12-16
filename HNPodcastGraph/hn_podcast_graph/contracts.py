"""Shared records for the stages of one research run.

Offsets count Unicode code points in Item.text, with an exclusive end.
Times from HN are Unix seconds. Retrieval and run times include a UTC offset.
"""

import hashlib
import json
from collections.abc import Mapping
from decimal import Decimal
from enum import Enum
from typing import Annotated, Literal, Self

from pydantic import (
    AwareDatetime, BaseModel, ConfigDict, Field, JsonValue, NonNegativeInt, PositiveInt,
    computed_field, model_validator,
)

Text = Annotated[str, Field(pattern=r"\S")]
Digest = Annotated[str, Field(pattern="^[0-9a-f]{64}$")]
Kind = Literal["show", "episode", "series"]
Stance = Literal["positive", "critical", "neutral", "unclear"]


class Record(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True, allow_inf_nan=False)


def stable_id(namespace: str, *parts: str | int) -> str:
    """Hash a typed tuple so punctuation in IDs, handles and URLs cannot collide."""
    data = json.dumps(parts, separators=(",", ":")).encode()
    return f"{namespace}:{hashlib.sha256(data).hexdigest()}"


class Span(Record):
    start: NonNegativeInt
    end: PositiveInt

    @model_validator(mode="after")
    def ordered(self) -> Self:
        if self.start >= self.end:
            raise ValueError("empty or reversed span")
        return self


class Link(Span):
    url: Text


class Item(Record):
    hn_id: PositiveInt
    parent_id: PositiveInt | None
    ordinal: NonNegativeInt  # zero-based in the parent's kids
    state: Literal["available", "deleted", "dead", "null", "empty", "failed"]
    retrieved_at: AwareDatetime
    digest: Digest | None
    time: NonNegativeInt | None = None
    author: Text | None = None
    text: str = ""
    links: list[Link] = Field(default_factory=list)
    error: Text | None = None

    @model_validator(mode="after")
    def check_content(self) -> Self:
        if self.state == "available":
            if not self.text.strip():
                raise ValueError("available item requires text")
        elif self.text or self.links or self.author:
            raise ValueError("unavailable item contains evidence")
        if (self.state == "failed") != (self.error is not None):
            raise ValueError("only a failed retrieval requires an error")
        if self.state != "failed" and self.digest is None:
            raise ValueError("missing response digest")
        if any(link.end > len(self.text) for link in self.links):
            raise ValueError("link outside item")
        return self


class Capture(Record):
    digest: Digest
    source: Text
    root_id: PositiveInt
    started_at: AwareDatetime
    ended_at: AwareDatetime
    normalization: Text
    start_descendants: NonNegativeInt | None
    end_descendants: NonNegativeInt | None
    end_kids: list[PositiveInt] | None
    items: list[Item]

    def post_id(self, hn_id: int) -> str:
        return stable_id("post", self.digest, hn_id)

    def mention_id(self, hn_id: int, mention: "Mention") -> str:
        return stable_id("mention", self.post_id(hn_id), self.normalization,
                         mention.start, mention.end, mention.kind)

    @model_validator(mode="after")
    def check_tree(self) -> Self:
        if self.ended_at < self.started_at:
            raise ValueError("capture times reversed")
        items = {i.hn_id: i for i in self.items}
        if len(items) != len(self.items) or self.root_id not in items:
            raise ValueError("missing root or duplicate item")
        if items[self.root_id].parent_id is not None:
            raise ValueError("root has a parent")
        if len({(i.parent_id, i.ordinal) for i in self.items}) != len(items):
            raise ValueError("duplicate sibling position")
        # Stop each walk at a proven path so every parent edge is visited once.
        connected = {self.root_id}
        for item in self.items:
            seen = set()
            while item.hn_id not in connected:
                if item.hn_id in seen or item.parent_id not in items:
                    raise ValueError("cyclic or missing parent")
                seen.add(item.hn_id)
                item = items[item.parent_id]
            connected.update(seen)
        return self


class Budget(Record):
    """USD cap for the whole run and upper-bound prices for this model."""
    max_usd: Annotated[Decimal, Field(ge=0)]
    input_usd_per_million: Annotated[Decimal, Field(gt=0)]
    output_usd_per_million: Annotated[Decimal, Field(gt=0)]


class Hypothesis(Record):
    name: Text
    confidence: Annotated[float, Field(ge=0, le=1)]
    method: Text
    reason: Text
    show_hint: Text | None = None
    url: Text | None = None


class Mention(Span):
    quote: Text
    kind: Kind
    stance: Stance
    context_ids: list[PositiveInt]
    hypotheses: list[Hypothesis] = Field(min_length=1)


class Extraction(Record):
    hn_id: PositiveInt
    status: Literal["ok", "failed", "unavailable"]
    mentions: list[Mention]
    error: Text | None = None

    @model_validator(mode="after")
    def check_status(self) -> Self:
        if self.status != "ok" and self.mentions:
            raise ValueError("mentions require success")
        if (self.status == "failed") != (self.error is not None):
            raise ValueError("only failed extraction requires an error")
        return self


def validate_extractions(capture: Capture, results: list[Extraction]) -> dict[str, Mention]:
    """Require one outcome per item and return the verified mention index."""
    items = {i.hn_id: i for i in capture.items}
    if len(results) != len(items) or {r.hn_id for r in results} != items.keys():
        raise ValueError("missing, duplicate or foreign extraction")
    mentions = {}
    for result in results:
        item = items[result.hn_id]
        if (item.state != "available") != (result.status == "unavailable"):
            raise ValueError("extraction availability mismatch")
        ancestors = set()
        parent = item.parent_id
        while parent is not None:
            if items[parent].state == "available":
                ancestors.add(parent)
            parent = items[parent].parent_id
        for mention in result.mentions:
            key = capture.mention_id(item.hn_id, mention)
            if key in mentions or mention.end > len(item.text) or (
                item.text[mention.start:mention.end] != mention.quote
            ):
                raise ValueError("duplicate or invalid mention span")
            if len(set(mention.context_ids) & ancestors) != len(mention.context_ids):
                raise ValueError("invalid or duplicate context")
            mentions[key] = mention
    return mentions


class PublisherCheck(Record):
    url: Text
    retrieved_at: AwareDatetime
    digest: Digest | None
    outcome: Literal["verified", "inconclusive", "failed"]
    reason: Text

    @model_validator(mode="after")
    def check_digest(self) -> Self:
        if self.outcome == "verified" and self.digest is None:
            raise ValueError("verified publisher evidence requires a digest")
        return self


class Target(Record):
    id: Text
    kind: Literal["show", "episode"]
    name: Text
    show_id: Text | None = None  # only for supported episode parentage
    checks: list[PublisherCheck] = Field(default_factory=list)


class Correction(Record):
    mention_id: Text
    hypothesis_index: NonNegativeInt | None  # None excludes the mention
    reason: Text
    stance: Stance | None = None


class Addition(Record):
    hn_id: PositiveInt
    mention: Mention
    reason: Text

    @model_validator(mode="after")
    def check_kind(self) -> Self:
        if self.mention.kind == "series":
            raise ValueError("only show and episode additions are supported")
        return self


class Review(Record):
    corrections: list[Correction] = Field(default_factory=list)
    additions: list[Addition] = Field(default_factory=list)

    def effective(self, originals: list[Extraction]) -> list[Extraction]:
        """Overlay spans without editing the extraction or its status."""
        if not self.additions:
            return originals
        rows = {r.hn_id: r.model_copy(update={"mentions": r.mentions.copy()}) for r in originals}
        if len(rows) != len(originals):
            raise ValueError("duplicate extraction")
        for addition in self.additions:
            row = rows.get(addition.hn_id)
            if not row or row.status != "ok":
                raise ValueError("addition requires an available post")
            row.mentions.append(addition.mention)
        return list(rows.values())

    def validate_choices(self, mentions: dict[str, Mention]) -> None:
        corrected = set()
        for change in self.corrections:
            key, i = change.mention_id, change.hypothesis_index
            if key in corrected or key not in mentions or (
                i is not None and not 0 <= i < len(mentions[key].hypotheses)
            ):
                raise ValueError("duplicate or invalid correction")
            corrected.add(key)


class Revision(Review):
    capture_digest: Digest
    normalization: Text
    baseline_digest: Digest

    def canonical(self) -> bytes:
        data = self.model_dump()
        data["corrections"].sort(key=lambda c: c["mention_id"])
        for addition in data["additions"]:
            addition["mention"]["context_ids"].sort()
        data["additions"].sort(key=lambda a: (
            a["hn_id"], a["mention"]["start"], a["mention"]["end"], a["mention"]["kind"],
        ))
        return json.dumps(data, sort_keys=True, separators=(",", ":")).encode()

    def digest(self) -> str:
        return hashlib.sha256(self.canonical()).hexdigest()


class CandidateOutcome(Enum):
    """The five possible (status, headline, broader) encodings on a CANDIDATE edge."""

    HEADLINE = ("resolved", True, True)
    BROADER_ONLY = ("ambiguous", False, True)
    AMBIGUOUS = ("ambiguous", False, False)
    PROVISIONAL = ("provisional", False, False)
    REJECTED = ("rejected", False, False)


class Candidate(Record, validate_assignment=True):
    mention_id: Text
    hypothesis_index: NonNegativeInt  # frozen order, never sorted by confidence
    target_id: Text
    outcome: CandidateOutcome = Field(exclude=True)
    support_note: Text | None = None

    @model_validator(mode="before")
    @classmethod
    def decode_outcome(cls, data):
        """Accept a typed decision or decode the three persisted edge properties."""
        if not isinstance(data, Mapping):
            return data
        data = dict(data)
        if isinstance(data.get("outcome"), CandidateOutcome):
            return data  # Record forbids additional persisted fields.
        status = data.pop("status", None)
        headline = data.pop("headline", None)
        broader = data.pop("broader", None)
        # Enum lookup alone also accepts integers equal to True or False.
        if ("outcome" in data or type(status) is not str
                or type(headline) is not bool or type(broader) is not bool):
            raise ValueError("invalid candidate properties")
        data["outcome"] = CandidateOutcome((status, headline, broader))
        return data

    @computed_field
    @property
    def status(self) -> str:
        return self.outcome.value[0]

    @computed_field
    @property
    def headline(self) -> bool:
        return self.outcome.value[1]

    @computed_field
    @property
    def broader(self) -> bool:
        return self.outcome.value[2]


class Resolution(Review):
    targets: list[Target]
    candidates: list[Candidate]

    def validate_against(self, mentions: dict[str, Mention]) -> None:
        targets = {t.id: t for t in self.targets}
        if len(targets) != len(self.targets):
            raise ValueError("duplicate target")
        for t in self.targets:
            if t.show_id is not None and (
                t.kind != "episode" or t.show_id not in targets or targets[t.show_id].kind != "show"
            ):
                raise ValueError("invalid episode parent")

        remaining = {(key, i) for key, m in mentions.items() for i in range(len(m.hypotheses))}
        self.validate_choices(mentions)
        selected = set()
        for c in self.candidates:
            ref = (c.mention_id, c.hypothesis_index)
            if ref not in remaining or c.target_id not in targets:
                raise ValueError("invalid candidate reference")
            remaining.remove(ref)
            target = targets[c.target_id]
            mention = mentions[c.mention_id]
            if (target.kind == "episode") != (mention.kind == "episode"):
                raise ValueError("candidate kind mismatch")
            if c.broader:
                if c.mention_id in selected:
                    raise ValueError("competing broader selection")
                if mention.kind == "series" or not any(t.outcome == "verified" for t in target.checks):
                    raise ValueError("ineligible broader selection")
                selected.add(c.mention_id)
        if remaining:
            raise ValueError("missing candidate")


class Pair(Record):
    left: Text
    right: Text
    weight: PositiveInt

    @model_validator(mode="after")
    def ordered(self) -> Self:
        if self.left >= self.right:
            raise ValueError("expected distinct show IDs in ascending order")
        return self


class Projection(Record):
    show_ids: list[Text]
    pairs: list[Pair]

    def digest(self) -> str:
        rows = sorted((p.left, p.right, p.weight) for p in self.pairs)
        data = json.dumps([sorted(self.show_ids), rows], separators=(",", ":")).encode()
        return hashlib.sha256(data).hexdigest()

    @model_validator(mode="after")
    def check_edges(self) -> Self:
        ids = set(self.show_ids)
        edges = {(p.left, p.right) for p in self.pairs}
        if len(ids) != len(self.show_ids) or len(edges) != len(self.pairs):
            raise ValueError("duplicate show or pair")
        if any(a not in ids or b not in ids for a, b in edges):
            raise ValueError("pair references unknown show")
        return self


class GDSResult(Record):
    show_id: Text
    component: NonNegativeInt
    community: NonNegativeInt
    betweenness: Annotated[float, Field(ge=0)]


class GDSRun(Record):
    projection_digest: Digest
    neo4j_version: Text
    gds_version: Text
    settings: dict[str, JsonValue]
    rows: list[GDSResult]

    def validate_against(self, projection: Projection) -> None:
        if self.projection_digest != projection.digest():
            raise ValueError("GDS projection digest mismatch")
        if len(self.rows) != len(projection.show_ids) or (
            {r.show_id for r in self.rows} != set(projection.show_ids)
        ):
            raise ValueError("missing, duplicate or foreign GDS result")


class Cost(Record):
    """Known token charges and separate outstanding reservations across attempts."""
    attempts: PositiveInt
    prompt_attempts: dict[Digest, PositiveInt]
    unknown_usage: NonNegativeInt
    input_tokens: NonNegativeInt
    output_tokens: NonNegativeInt
    measured_usd: Annotated[Decimal, Field(ge=0)]
    reserved_usd: Annotated[Decimal, Field(ge=0)]


class RunProvenance(Record):
    run_id: Text
    capture_digest: Digest
    model: Text
    prompt_digest: Digest
    schema_digest: Digest
    dependencies: dict[Text, Text]
    budget: Budget | None = None
    cost: Cost | None = None
    counts: dict[Text, NonNegativeInt] = Field(default_factory=dict)
    correction_digest: Digest | None = None
    baseline_digest: Digest | None = None
    revision_digest: Digest | None = None


# GraphRAG property types. Each node also has a reserved STRING id (Neo4jNode.id).
# Omit absent optional fields. Encode compound values as canonical JSON strings.
NODE_PROPERTIES = {
    "Capture": {
        "source": "STRING", "root_id": "INTEGER", "started_at": "STRING", "ended_at": "STRING",
        "normalization": "STRING", "start_descendants": "INTEGER", "end_descendants": "INTEGER",
        "end_kids_json": "STRING", "run_id": "STRING", "model": "STRING", "prompt_digest": "STRING",
        "schema_digest": "STRING", "budget_json": "STRING",
        "cost_json": "STRING", "counts_json": "STRING", "correction_digest": "STRING",
        "evidence_digest": "STRING", "baseline_digest": "STRING", "revision_digest": "STRING",
        "dependencies_json": "STRING", "projection_digest": "STRING",
        "neo4j_version": "STRING", "gds_version": "STRING", "settings_json": "STRING",
    },
    "Post": {
        "hn_id": "INTEGER", "parent_id": "INTEGER", "ordinal": "INTEGER", "state": "STRING",
        "time": "INTEGER", "retrieved_at": "STRING", "digest": "STRING", "text": "STRING",
        "links_json": "STRING", "error": "STRING", "extraction_status": "STRING",
        "extraction_error": "STRING",
    },
    "Contributor": {"handle": "STRING"},
    "Mention": {
        "start": "INTEGER", "end": "INTEGER", "quote": "STRING", "kind": "STRING",
        "stance": "STRING", "normalization": "STRING", "correction_json": "STRING",
        "addition_reason": "STRING",
    },
    "Show": {
        "name": "STRING", "supporters": "INTEGER", "component": "INTEGER",
        "community": "INTEGER", "betweenness": "FLOAT",
    },
    "Episode": {"name": "STRING"},
    "Source": {"url": "STRING", "retrieved_at": "STRING", "digest": "STRING"},
}
EDGE_PROPERTIES = {
    "PART_OF": {}, "REPLY_TO": {}, "WROTE": {}, "HAS_MENTION": {}, "USES_CONTEXT": {},
    "CANDIDATE": {
        "hypothesis_index": "INTEGER", "name": "STRING", "confidence": "FLOAT",
        "method": "STRING", "reason": "STRING", "show_hint": "STRING", "url": "STRING",
        "status": "STRING", "headline": "BOOLEAN", "broader": "BOOLEAN",
        "support_note": "STRING",
    },
    "PUBLISHED": {},
    "EVIDENCED_BY": {"outcome": "STRING", "reason": "STRING"},
    "CO_RECOMMENDED": {"weight": "INTEGER", "jaccard": "FLOAT", "support_json": "STRING"},
}
PATTERNS = [
    ("Post", "PART_OF", "Capture"),
    ("Post", "REPLY_TO", "Post"),
    ("Contributor", "WROTE", "Post"),
    ("Post", "HAS_MENTION", "Mention"),
    ("Mention", "USES_CONTEXT", "Post"),
    ("Mention", "CANDIDATE", "Show"),
    ("Mention", "CANDIDATE", "Episode"),
    ("Show", "PUBLISHED", "Episode"),
    ("Show", "EVIDENCED_BY", "Source"),
    ("Episode", "EVIDENCED_BY", "Source"),
    ("Show", "CO_RECOMMENDED", "Show"),
]
