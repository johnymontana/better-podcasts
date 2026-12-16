"""Hand-counted synthetic threads. No extraction, network or database required."""

from pathlib import Path

import pytest
from pydantic import TypeAdapter

from hn_podcast_graph.contracts import (
    Candidate, CandidateOutcome, Capture, Correction, Extraction, Hypothesis, Item, Mention, Pair,
    Projection, Resolution, Target, stable_id,
)
from hn_podcast_graph.measures import (
    Discussion, Measures, PostStance, Recommendation, Reply, Support, item_url, measure,
)

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture
def example():
    capture = Capture.model_validate_json((FIXTURES / "capture.json").read_bytes())
    extractions = TypeAdapter(list[Extraction]).validate_json((FIXTURES / "extractions.json").read_bytes())
    resolution = Resolution.model_validate_json((FIXTURES / "resolution.json").read_bytes())
    return capture, extractions, resolution


def link(left, right, weight, jaccard, *support):
    return Recommendation(
        left=left, right=right, weight=weight, jaccard=jaccard,
        support=sorted([Support(contributor_id=author, left_posts=a, right_posts=b)
                        for author, a, b in support], key=lambda s: s.contributor_id),
    )


@pytest.mark.parametrize("analysis_set", ["headline", "broader"])
def test_worked_example(example, analysis_set):
    capture, _, resolution = example
    result = measure(*example, analysis_set=analysis_set)
    a, b, c = [t.id for t in resolution.targets if t.kind == "show"]
    ada, bea = [stable_id("contributor", capture.digest, name) for name in ("Ada", "Bea")]
    assert result.projection == Projection.model_validate_json((FIXTURES / "projection.json").read_bytes())
    assert result.projection.show_ids == [a, b, c]
    assert result.links == [link(a, b, 2, 1.0, (ada, [2, 3], [2, 3]), (bea, [4], [5]))]
    assert result.supporters == {a: 2, b: 2, c: 1}
    assert result.recommenders == 3
    assert result.longest_list_size == 2
    assert result.excluded_contributors == sorted([ada, bea])
    assert result.without_longest == []
    assert (result.total_mentions, result.included_mentions) == (9, 8)
    assert result.episodes == []  # Two competing interviews, neither eligible.
    assert [(r.target_id, r.posts, r.contributors, r.stances["critical"], r.direct_replies,
             r.on_target_replies) for r in result.shows] == [
        (b, 4, 3, 1, 1, 0), (a, 3, 2, 0, 0, 0), (c, 1, 1, 0, 1, 0),
    ]
    assert item_url(7) == "https://news.ycombinator.com/item?id=7"


def thread(example, rows):
    """Rows give parent, handle and spans. E/F are episodes of B, ~ a broader-only
    positive with alternative D, and a missing text marks a deleted position.
    """
    template, _, targets = example
    items, extractions, candidates = [], [], []
    checks = targets.targets[0].checks
    entities = {
        k: Target(id=k, name=k, kind="episode" if k in "EF" else "show",
                  show_id="B" if k in "EF" else None, checks=checks)
        for k in "ABCDEF"
    }
    stances = {"+": "positive", "-": "critical", "=": "neutral", "?": "unclear", "~": "positive"}
    for n, (parent, author, text) in enumerate(rows, 1):
        items.append(Item(hn_id=n, parent_id=parent, ordinal=n - 1, author=author, text=text or "",
                          state="available" if text else "deleted", digest="a" * 64,
                          retrieved_at=template.started_at))
        mentions = []
        for i, (name, symbol) in enumerate((text or "").split()):
            choices = [(name, 0.75), ("D", 0.25)] if symbol == "~" else [(name, 1.0)]
            span = Mention(
                start=3 * i, end=3 * i + 1, quote=name, stance=stances[symbol],
                kind=entities[name].kind, context_ids=[],
                hypotheses=[Hypothesis(name=k, confidence=p, method="name", reason="fixture")
                            for k, p in choices],
            )
            mentions.append(span)
            for j, hypothesis in enumerate(span.hypotheses):
                outcome = CandidateOutcome.HEADLINE
                if symbol == "~":
                    outcome = CandidateOutcome.AMBIGUOUS if j else CandidateOutcome.BROADER_ONLY
                candidates.append(Candidate(
                    mention_id=template.mention_id(n, span), hypothesis_index=j,
                    target_id=hypothesis.name, outcome=outcome,
                ))
        extractions.append(Extraction(hn_id=n, status="ok" if text else "unavailable", mentions=mentions))
    capture = Capture.model_validate(template.model_dump() | {"items": items})
    return capture, extractions, Resolution(targets=list(entities.values()), candidates=candidates)


def discussion(target, posts, contributors, stances, direct, addressed, agree, disagree,
               comparable, excluded, sources, replies):
    return Discussion(
        target_id=target, posts=posts, contributors=contributors,
        stances=dict(zip(("positive", "critical", "neutral", "unclear", "mixed"), stances, strict=True)),
        direct_replies=direct, on_target_replies=addressed, agreements=agree, disagreements=disagree,
        comparable_replies=comparable, excluded=excluded, sources=sources,
        replies=[Reply(parent_id=p, reply_id=r, outcome=outcome) for p, r, outcome in replies],
    )


@pytest.mark.parametrize("analysis_set, projection", [
    ("headline", Projection(show_ids=["A", "B"], pairs=[Pair(left="A", right="B", weight=1)])),
    ("broader", Projection(show_ids=["A", "B", "C"], pairs=[
        Pair(left="A", right="B", weight=2), Pair(left="A", right="C", weight=1),
        Pair(left="B", right="C", weight=1),
    ])),
])
def test_complete_tables_and_source_paths(example, analysis_set, projection):
    capture, extractions, resolution = thread(example, [
        (None, "Ann", "A+ A+ B+ E+"),  # 1
        (1, "Ben", "A+ A+"),
        (1, "Cal", "A- E-"),
        (1, None, "A+"),
        (1, "Ann", "A+"),
        (1, "Dee", "A+ A-"),
        (1, "Eve", "A="),
        (1, "Fay", "A?"),
        (1, "Gus", "A~ B+"),  # 9
        (4, "Ben", "A-"),
        (6, "Cal", "A-"),
        (3, "Dee", "A-"),
        (1, None, None),
        (1, "Ivy", "E-"),  # Corrected to positive. No endorsement of B.
        (1, "Gus", "C~"),
    ])

    def author(handle):
        return stable_id("contributor", capture.digest, handle) if handle else None

    def source(n, handle, stance, *positions, resolved=True):
        ids = [capture.mention_id(n, extractions[n - 1].mentions[i]) for i in positions]
        return PostStance(hn_id=n, contributor_id=author(handle), stance=stance,
                          mention_ids=sorted(ids), resolved=resolved)

    correction = Correction(mention_id=capture.mention_id(14, extractions[13].mentions[0]),
                            hypothesis_index=0, stance="positive", reason="fixture")
    resolution.corrections.append(correction)
    a_sources = [
        source(1, "Ann", "positive", 0, 1), source(2, "Ben", "positive", 0, 1),
        source(3, "Cal", "critical", 0), source(4, None, "positive", 0),
        source(5, "Ann", "positive", 0), source(6, "Dee", "mixed", 0, 1),
        source(7, "Eve", "neutral", 0), source(8, "Fay", "unclear", 0),
        source(10, "Ben", "critical", 0), source(11, "Cal", "critical", 0),
        source(12, "Dee", "critical", 0),
    ]
    excluded = dict(missing_author=2, self_reply=1, mixed=2, neutral=1, unclear=1, unavailable=1)

    def replies_to_a(outcome_9):
        return [
            (1, 2, "agree"), (1, 3, "disagree"), (1, 4, "missing_author"), (1, 5, "self_reply"),
            (1, 6, "mixed"), (1, 7, "neutral"), (1, 8, "unclear"),
            (1, 9, outcome_9), (1, 13, "unavailable"), (1, 14, "no_match"), (1, 15, "no_match"),
            (3, 12, "agree"), (4, 10, "missing_author"), (6, 11, "mixed"),
        ]

    b = discussion(
        "B", 2, 2, (2, 0, 0, 0, 0), 11, 1, 1, 0, 1, dict(no_match=9, unavailable=1),
        [source(1, "Ann", "positive", 2), source(9, "Gus", "positive", 1)],
        [(1, i, "no_match") for i in range(2, 9)] +
        [(1, 9, "agree"), (1, 13, "unavailable"), (1, 14, "no_match"), (1, 15, "no_match")],
    )
    c = discussion("C", 1, 1, (1, 0, 0, 0, 0), 0, 0, 0, 0, 0, {},
                   [source(15, "Gus", "positive", 0, resolved=False)], [])
    e = discussion(
        "E", 3, 3, (2, 1, 0, 0, 0), 12, 2, 1, 1, 2, dict(no_match=9, unavailable=1),
        [source(1, "Ann", "positive", 3), source(3, "Cal", "critical", 1),
         source(14, "Ivy", "positive", 0)],
        [(1, 2, "no_match"), (1, 3, "disagree")] +
        [(1, i, "no_match") for i in range(4, 10)] +
        [(1, 13, "unavailable"), (1, 14, "agree"), (1, 15, "no_match"), (3, 12, "no_match")],
    )
    ann, gus = author("Ann"), author("Gus")
    ann_ab = (ann, [1, 5], [1])
    shared = dict(analysis_set=analysis_set, total_mentions=21, episodes=[e], recommenders=3)
    if analysis_set == "headline":
        a = discussion("A", 11, 6, (4, 4, 1, 1, 1), 14, 10, 2, 1, 3,
                       dict(excluded, no_match=3), a_sources, replies_to_a("no_match"))
        expected = Measures(
            **shared, included_mentions=19, shows=[a, b], supporters={"A": 2, "B": 2},
            links=[link("A", "B", 1, 1/3, ann_ab)],
            longest_list_size=2, excluded_contributors=[ann], without_longest=[],
        )
    else:
        a_sources.insert(8, source(9, "Gus", "positive", 0, resolved=False))
        a = discussion("A", 12, 7, (5, 4, 1, 1, 1), 14, 11, 2, 1, 3,
                       dict(excluded, no_match=2, unresolved=1), a_sources, replies_to_a("unresolved"))
        expected = Measures(
            **shared, included_mentions=21, shows=[a, b, c], supporters={"A": 3, "B": 2, "C": 1},
            links=[link("A", "B", 2, 2/3, ann_ab, (gus, [9], [9])),
                   link("A", "C", 1, 1/3, (gus, [9], [15])),
                   link("B", "C", 1, 1/2, (gus, [9], [15]))],
            longest_list_size=3, excluded_contributors=[gus],
            without_longest=[link("A", "B", 1, 1/2, ann_ab)],
        )

    def check_result():
        result = measure(capture, extractions, resolution, analysis_set=analysis_set)
        assert result == expected
        assert result.projection == projection

    check_result()
    assert extractions[13].mentions[0].stance == "critical"
    capture.items.reverse()
    extractions.reverse()
    for extraction in extractions:
        extraction.mentions.reverse()
    resolution.candidates.reverse()
    resolution.targets.reverse()
    check_result()


def test_tied_lists_and_rankings(example):
    capture, extractions, resolution = thread(example, [
        (None, "Ada", "A+ B+ C+"),
        (1, "Bea", "A+ B+ C+"),
        (1, "Cal", "A+ C+"),
        (1, "Dee", "B+ C+"),
        (1, "Eve", "B+"),
        (1, "Fay", "F+"),
        (1, "Gus", "F+"),
        (1, "Fay", "E+"),
        (1, "Fay", "E+"),
        (1, "Ada", "D-"),
        (1, "Bea", "D-"),
    ])
    result = measure(capture, extractions, resolution)
    ada, bea, cal, dee = [stable_id("contributor", capture.digest, name)
                          for name in ("Ada", "Bea", "Cal", "Dee")]
    assert [r.target_id for r in result.shows] == ["B", "C", "A", "D"]
    assert [r.target_id for r in result.episodes] == ["F", "E"]
    assert result.supporters == {"A": 3, "B": 4, "C": 4, "D": 0}
    assert result.projection == Projection(show_ids=["A", "B", "C", "D"], pairs=[
        Pair(left="A", right="B", weight=2), Pair(left="A", right="C", weight=3),
        Pair(left="B", right="C", weight=3),
    ])
    both = [(ada, [1], [1]), (bea, [2], [2])]
    assert result.links == [
        link("A", "C", 3, 3/4, *both, (cal, [3], [3])),
        link("B", "C", 3, 3/5, *both, (dee, [4], [4])),
        link("A", "B", 2, 2/5, *both),
    ]
    assert result.longest_list_size == 3
    assert result.excluded_contributors == sorted([ada, bea])
    assert result.without_longest == [
        link("A", "C", 1, 1/2, (cal, [3], [3])),
        link("B", "C", 1, 1/3, (dee, [4], [4])),
    ]


@pytest.mark.parametrize("analysis_set", ["headline", "broader"])
def test_no_mentions(example, analysis_set):
    capture, extractions, _ = example
    for extraction in extractions:
        extraction.mentions.clear()
    empty = Resolution(targets=[], candidates=[])
    result = measure(capture, extractions, empty, analysis_set=analysis_set)
    assert result.projection == Projection(show_ids=[], pairs=[])
    assert result == Measures(
        analysis_set=analysis_set, total_mentions=0, included_mentions=0, shows=[], episodes=[],
        recommenders=0, supporters={}, links=[],
        longest_list_size=0, excluded_contributors=[], without_longest=[],
    )


def test_invalid_or_incomplete_evidence(example):
    capture, extractions, resolution = example
    with pytest.raises(ValueError, match="analysis set"):
        measure(*example, analysis_set="all")
    with pytest.raises(ValueError, match="missing"):
        measure(capture, extractions[:-1], resolution)
    extractions[-1] = Extraction(hn_id=9, status="failed", mentions=[], error="timeout")
    with pytest.raises(ValueError, match="Incomplete"):
        measure(*example)
