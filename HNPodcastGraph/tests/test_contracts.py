import json
from decimal import Decimal
from itertools import product
from pathlib import Path
from types import MappingProxyType

import pytest
from pydantic import TypeAdapter, ValidationError

from hn_podcast_graph.contracts import (
    Addition, Budget, Candidate, CandidateOutcome, Capture, Correction, Extraction, GDSResult, GDSRun,
    Hypothesis, Pair, Projection, Resolution, Revision, RunProvenance, stable_id, validate_extractions,
)


FIXTURES = Path(__file__).parent / "fixtures"


def read(name, record):
    schema = TypeAdapter(record)
    value = schema.validate_json((FIXTURES / name).read_bytes())
    assert schema.validate_json(schema.dump_json(value)) == value
    return value


@pytest.fixture
def capture():
    return read("capture.json", Capture)


@pytest.fixture
def extractions():
    return read("extractions.json", list[Extraction])


@pytest.fixture
def resolution():
    return read("resolution.json", Resolution)


def test_worked_example(capture, extractions, resolution):
    items = json.loads((FIXTURES / "items.json").read_text())
    assert {str(i.hn_id) for i in capture.items} == items.keys()
    assert capture.items[7].state == "deleted" and capture.items[8].parent_id == 8
    assert extractions[7].status == "unavailable"
    assert extractions[8].status == "ok" and not extractions[8].mentions
    link = capture.items[3].links[0]
    assert capture.items[3].text[link.start:link.end] == "A"

    mentions = validate_extractions(capture, extractions)
    resolution.validate_against(mentions)
    assert len(mentions) == 9
    assert len(resolution.candidates) == 10
    interview = extractions[6].mentions[0]
    assert interview.context_ids == [6]
    choices = [c for c in resolution.candidates if c.mention_id == capture.mention_id(7, interview)]
    assert len({c.target_id for c in choices}) == 2
    assert all(not c.headline and not c.broader for c in choices)

    projection = read("projection.json", Projection)
    shows = {t.name: t.id for t in resolution.targets if t.kind == "show"}
    assert sorted(shows.values()) == projection.show_ids
    a, b = sorted([shows["A"], shows["B"]])
    assert projection.pairs == [Pair(left=a, right=b, weight=2)]


def test_post_and_mention_keys(capture, extractions):
    mention = extractions[1].mentions[0]
    key = capture.mention_id(2, mention)
    assert key != capture.mention_id(3, mention)
    assert key != capture.mention_id(2, extractions[1].mentions[1])
    assert key != capture.model_copy(update={"normalization": "v2"}).mention_id(2, mention)
    assert key != capture.model_copy(update={"digest": "a" * 64}).mention_id(2, mention)
    mention.hypotheses[0].confidence = 0.5
    assert key == capture.mention_id(2, mention)
    assert stable_id("provisional", key, 0) != stable_id("provisional", key, 1)
    assert stable_id("episode", "A", "guid", "x") != stable_id("episode", "B", "guid", "x")


@pytest.mark.parametrize("bad", [-0.01, 1.01, float("nan"), float("inf"), "0.9", True])
def test_confidence(bad):
    fields = dict(name="Episode", method="description", reason="Two possible episodes")
    with pytest.raises(ValidationError):
        Hypothesis(**fields, confidence=bad)
    for bound in (0.0, 1.0):
        assert Hypothesis(**fields, confidence=bound).confidence == bound


def test_missing_parent_or_out_of_bounds_link(capture):
    data = capture.model_dump()
    data["items"][8]["parent_id"] = 99
    with pytest.raises(ValidationError, match="parent"):
        Capture.model_validate(data)
    data = capture.model_dump()
    data["items"][3]["links"][0]["end"] = 1000
    with pytest.raises(ValidationError, match="link"):
        Capture.model_validate(data)


def test_failed_extraction_is_distinct_from_success(capture, extractions):
    with pytest.raises(ValidationError):
        Extraction(hn_id=9, status="failed", mentions=[])
    with pytest.raises(ValueError, match="missing"):
        validate_extractions(capture, extractions[:-1])
    extractions[-1] = Extraction(hn_id=9, status="failed", mentions=[], error="timeout")
    assert len(validate_extractions(capture, extractions)) == 9
    extractions[-1] = Extraction(hn_id=9, status="unavailable", mentions=[])
    with pytest.raises(ValueError, match="availability"):
        validate_extractions(capture, extractions)


def test_quote_and_context_must_belong_to_source(capture, extractions):
    mention = extractions[6].mentions[0]
    mention.context_ids = [2]
    with pytest.raises(ValueError, match="context"):
        validate_extractions(capture, extractions)
    mention.context_ids = [6]
    mention.quote = "different interview"
    with pytest.raises(ValueError, match="span"):
        validate_extractions(capture, extractions)


def test_invalid_resolution_references(capture, extractions, resolution):
    mentions = validate_extractions(capture, extractions)
    choice = resolution.candidates[-1]
    resolution.corrections.append(Correction(mention_id=choice.mention_id, hypothesis_index=2,
                                            reason="Manual selection"))
    with pytest.raises(ValueError, match="correction"):
        resolution.validate_against(mentions)
    resolution.corrections.clear()
    choice.target_id = "unknown"
    with pytest.raises(ValueError, match="reference"):
        resolution.validate_against(mentions)


@pytest.mark.parametrize("field", ["status", "headline", "broader"])
def test_candidate_properties_are_read_only(resolution, field):
    choice = resolution.candidates[0]
    with pytest.raises(AttributeError):
        setattr(choice, field, getattr(choice, field))


def test_candidate_requires_an_actual_decision(resolution):
    choice = resolution.candidates[0]
    with pytest.raises(ValidationError):
        choice.outcome = CandidateOutcome.HEADLINE.value
    assert choice.outcome is CandidateOutcome.HEADLINE


# Persisted triples are the compatibility contract, independent of enum values.
ENCODINGS = {
    ("resolved", True, True): CandidateOutcome.HEADLINE,
    ("ambiguous", False, True): CandidateOutcome.BROADER_ONLY,
    ("ambiguous", False, False): CandidateOutcome.AMBIGUOUS,
    ("provisional", False, False): CandidateOutcome.PROVISIONAL,
    ("rejected", False, False): CandidateOutcome.REJECTED,
}


@pytest.mark.parametrize("triple, outcome", ENCODINGS.items())
def test_candidate_encoding(resolution, triple, outcome):
    fields = resolution.candidates[0].model_dump(exclude_computed_fields=True)
    candidate = Candidate(**fields, outcome=outcome)
    status, headline, broader = triple
    expected = dict(fields, status=status, headline=headline, broader=broader)
    data = candidate.model_dump()
    assert data == expected
    assert data["headline"] is headline and data["broader"] is broader
    assert Candidate.model_validate(data) == candidate
    assert Candidate.model_validate(MappingProxyType(data)) == candidate
    assert data == expected
    assert Candidate.model_validate_json(candidate.model_dump_json()) == candidate

    resolution.candidates[0] = candidate
    nested = resolution.model_dump()
    assert Resolution.model_validate(nested) == resolution
    assert nested == resolution.model_dump()
    assert Resolution.model_validate_json(resolution.model_dump_json()) == resolution


@pytest.mark.parametrize("properties", [
    dict(status=status, headline=headline, broader=broader)
    for status, headline, broader in product(
        ["resolved", "ambiguous", "provisional", "rejected"], [False, True], [False, True]
    )
    if (status, headline, broader) not in ENCODINGS
] + [
    dict(status="resolved", headline=1, broader=True),
    dict(status="ambiguous", headline=False, broader=0),
    dict(status="rejected", headline="false", broader=False),
    dict(status="resolved", headline=True, broader="true"),
    dict(status="unknown", headline=False, broader=False),
    dict(status=None, headline=False, broader=False),
    dict(status=["resolved"], headline=True, broader=True),
    dict(headline=True, broader=True),
    dict(status="resolved", broader=True),
    dict(status="resolved", headline=True),
    dict(status="resolved", headline=True, broader=True, extra=True),
    dict(status="resolved", headline=True, broader=True, outcome=("resolved", True, True)),
    dict(outcome=("resolved", True, True)),
    {},
])
def test_invalid_candidate_encoding(properties):
    data = dict(mention_id="m", hypothesis_index=0, target_id="t", **properties)
    for model, value in [(Candidate, data), (Resolution, dict(targets=[], candidates=[data]))]:
        with pytest.raises(ValidationError):
            model.model_validate(value)
        assert data == dict(mention_id="m", hypothesis_index=0, target_id="t", **properties)
        with pytest.raises(ValidationError):
            model.model_validate_json(json.dumps(value))


def test_reject_typed_decision_with_persisted_fields(resolution):
    data = resolution.candidates[0].model_dump()
    with pytest.raises(ValidationError):
        Candidate(**data, outcome=CandidateOutcome.HEADLINE)


def test_broader_selection_requires_verified_evidence(capture, extractions, resolution):
    mentions = validate_extractions(capture, extractions)
    choice = resolution.candidates[-2]
    choice.outcome = CandidateOutcome.BROADER_ONLY
    resolution.validate_against(mentions)
    next(t for t in resolution.targets if t.id == choice.target_id).checks.clear()
    with pytest.raises(ValueError, match="ineligible broader selection"):
        resolution.validate_against(mentions)


def test_broader_selection_cannot_compete_with_headline(capture, extractions, resolution):
    mentions = validate_extractions(capture, extractions)
    first, second = resolution.candidates[-2:]
    first.outcome = CandidateOutcome.BROADER_ONLY
    resolution.validate_against(mentions)
    second.outcome = CandidateOutcome.HEADLINE
    with pytest.raises(ValueError, match="competing broader selection"):
        resolution.validate_against(mentions)


def test_projection_and_gds_coverage():
    projection = read("projection.json", Projection)
    with pytest.raises(ValidationError):
        Pair(left="B", right="A", weight=2)
    with pytest.raises(ValidationError):
        Pair(left="A", right="B", weight=0)
    with pytest.raises(ValidationError):
        Projection(show_ids=["A"], pairs=[Pair(left="A", right="B", weight=1)])
    run = GDSRun(projection_digest=projection.digest(), neo4j_version="fixture", gds_version="fixture",
                 settings={"concurrency": 1},
                 rows=[GDSResult(show_id=s, component=0, community=0, betweenness=0.0)
                       for s in projection.show_ids])
    GDSRun.model_validate_json(run.model_dump_json()).validate_against(projection)
    projection.show_ids.reverse()
    run.validate_against(projection)
    run.rows.pop()
    with pytest.raises(ValueError, match="missing"):
        run.validate_against(projection)


def test_run_provenance(capture):
    record = RunProvenance(run_id="fixture", capture_digest=capture.digest, model="offline",
                           prompt_digest="b" * 64, schema_digest="c" * 64,
                           dependencies={"relate-db": "1.6.0"})
    assert RunProvenance.model_validate_json(record.model_dump_json()) == record


def test_budget_uses_decimal_dollars():
    prices = dict(input_usd_per_million=Decimal("0.25"), output_usd_per_million=Decimal("1.50"))
    cap = Budget(max_usd=Decimal("0.01"), **prices)
    assert Budget.model_validate_json(cap.model_dump_json()) == cap
    for bad in (Decimal("-0.01"), Decimal("NaN"), 0.1):
        with pytest.raises(ValidationError):
            Budget(max_usd=bad, **prices)


def test_review_spans_and_digest(capture, extractions):
    first = extractions[1].mentions.pop()
    second = extractions[6].mentions.pop()
    a = Addition(hn_id=2, mention=first, reason="Missing show")
    b = Addition(hn_id=7, mention=second, reason="Missing episode")
    revision = Revision(capture_digest=capture.digest, normalization=capture.normalization,
                        baseline_digest="a" * 64, additions=[a, b])
    expected = revision.digest()
    revision.additions.reverse()
    assert revision.digest() == expected
    assert Revision.model_validate_json(revision.canonical()).digest() == expected
    b.mention.hypotheses.reverse()
    assert revision.digest() != expected

    duplicate = Addition(hn_id=2, mention=extractions[1].mentions[0], reason="Already present")
    for invalid in ([a, a], [duplicate], [a.model_copy(update={"hn_id": 8})],
                    [a.model_copy(update={"hn_id": 1000})]):
        revision.additions = invalid
        with pytest.raises(ValueError):
            validate_extractions(capture, revision.effective(extractions))

    for change in (dict(end=9999), dict(quote="A different quote"), dict(context_ids=[6, 6]),
                   dict(context_ids=[2]), dict(context_ids=[8])):
        revision.additions = [b.model_copy(update={"mention": second.model_copy(update=change)})]
        with pytest.raises(ValueError):
            validate_extractions(capture, revision.effective(extractions))

    for change in (dict(kind="series"), dict(start=-1), dict(hypotheses=[]), dict(stance="good")):
        with pytest.raises(ValidationError):
            Addition(hn_id=7, mention=second.model_dump() | change, reason="Test")
    with pytest.raises(ValidationError):
        Addition(hn_id=7, mention=second, reason=" ")


def test_deep_tree_with_children_first(capture):
    data = capture.model_dump()
    root, reply = data["items"][:2]
    chain = [dict(reply, hn_id=i, parent_id=i - 1) for i in range(10_000, 1, -1)]
    data["items"] = [*chain, root]
    assert len(Capture.model_validate(data).items) == 10_000


@pytest.mark.parametrize(("index", "change", "reason"), [
    (0, {"parent_id": 2}, "root has a parent"),
    (1, {"hn_id": 3}, "duplicate item"),
    (2, {"ordinal": 0}, "duplicate sibling"),
    (2, {"parent_id": None}, "missing parent"),
    (2, {"parent_id": 3}, "cyclic"),
    (5, {"parent_id": 7}, "cyclic"),
])
def test_invalid_tree(capture, index, change, reason):
    data = capture.model_dump()
    data["items"][index].update(change)
    with pytest.raises(ValidationError, match=reason):
        Capture.model_validate(data)
