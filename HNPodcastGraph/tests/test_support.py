import json
from pathlib import Path

import pytest
from pydantic import TypeAdapter

from hn_podcast_graph.contracts import Capture, Extraction, Mention
from hn_podcast_graph.extract import CHUNK
from .support import guess, responses

FIXTURES = Path(__file__).parent / "fixtures"


@pytest.fixture
def expectations():
    capture = Capture.model_validate_json((FIXTURES / "capture.json").read_bytes())
    results = TypeAdapter(list[Extraction]).validate_json((FIXTURES / "extractions.json").read_bytes())
    return capture, results


def test_responses_follow_capture_order(expectations):
    capture, results = expectations
    capture.items = capture.items[6:] + capture.items[:6]
    capture_before = capture.model_dump()
    ordered = results[6:] + results[:6]
    expected = responses(capture, ordered)
    quotes = [[mention["quote"] for mention in json.loads(reply.choices[0].message.content)["mentions"]]
              for reply in expected]
    assert quotes == [["that interview"], [], [], ["A", "B"], ["A", "B"], ["A"], ["B"], ["B", "C"]]

    for reordered in (results, list(reversed(ordered))):
        results_before = [result.model_dump() for result in reordered]
        assert responses(capture, reordered) == expected
        assert [result.model_dump() for result in reordered] == results_before
    assert capture.model_dump() == capture_before


def test_responses_reject_failed_available_item(expectations):
    capture, results = expectations
    failed = Extraction(hn_id=2, status="failed", mentions=[], error="invalid_response")
    expectations = [results[0], failed, *results[2:]]
    with pytest.raises(ValueError, match="HN item 2: invalid_response"):
        responses(capture, expectations)


def test_responses_reject_duplicate_expectation(expectations):
    capture, results = expectations
    with pytest.raises(ValueError, match="duplicate"):
        responses(capture, [results[0], *results[:-1]])


def test_responses_keep_overlapping_quotes_in_their_windows(expectations):
    capture, _ = expectations
    root = capture.items[0]
    root.text = "x" * (CHUNK - 4) + "ABABA ABA"
    capture.items = [root]
    mentions = [
        Mention(start=start, end=start + 3, quote="ABA", kind="show", stance="positive",
                context_ids=[], hypotheses=[guess("ABA")])
        for start in (CHUNK - 2, CHUNK + 2)
    ]
    results = [Extraction(hn_id=root.hn_id, status="ok", mentions=mentions)]
    first, second = responses(capture, results)
    for reply, occurrence in ((first, 1), (second, 0)):
        mention, = json.loads(reply.choices[0].message.content)["mentions"]
        assert (mention["quote"], mention["occurrence"]) == ("ABA", occurrence)
