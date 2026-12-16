"""Synthetic study fixtures and response builders."""

import json
from dataclasses import dataclass
from pathlib import Path
from types import SimpleNamespace

import httpx
from pydantic import TypeAdapter

from hn_podcast_graph.contracts import Capture, Extraction, Hypothesis, validate_extractions
from hn_podcast_graph.extract import _windows


def load_extraction_fixture() -> tuple[Capture, list[Extraction]]:
    fixtures = Path(__file__).parent / "fixtures"
    capture = Capture.model_validate_json((fixtures / "capture.json").read_bytes())
    extractions = TypeAdapter(list[Extraction]).validate_json((fixtures / "extractions.json").read_bytes())
    return capture, extractions


def response(*mentions, raw=None, report_usage=True):
    content = json.dumps({"mentions": mentions}) if raw is None else raw
    usage = SimpleNamespace(prompt_tokens=200, completion_tokens=20, total_tokens=220)
    choice = SimpleNamespace(message=SimpleNamespace(content=content))
    return SimpleNamespace(choices=[choice], usage=usage if report_usage else None)


def responses(capture, results):
    validate_extractions(capture, results)
    items = {item.hn_id: item for item in capture.items}
    expected = {result.hn_id: result for result in results}
    replies = []
    for item in capture.items:
        if item.state != "available":
            continue
        result = expected[item.hn_id]
        if result.status == "failed":
            raise ValueError(f"Failed extraction expectation for HN item {item.hn_id}: {result.error}")
        for offset, window in _windows(item, items):
            text = window["text"] + window["continuation"]
            references = []
            for mention in result.mentions:
                start = mention.start - offset
                if 0 <= start < len(window["text"]):
                    # Grounding advances one character per match, including overlapping quotes.
                    assert text.startswith(mention.quote, start)
                    occurrence = sum(text.startswith(mention.quote, i) for i in range(start))
                    references.append(dict(mention.model_dump(exclude={"start", "end"}),
                                           occurrence=occurrence))
            replies.append(response(*references))
    return replies


FEED = "https://publisher.example/feed"
PAGE = "https://publisher.example/episode"


@dataclass(frozen=True)
class Route:
    status: int
    headers: dict[str, str]
    body: str

    def response(self):
        return httpx.Response(self.status, headers=self.headers, stream=httpx.ByteStream(self.body.encode()))


def html(body):
    return Route(200, {"content-type": "text/html"}, body)


def feed(name="Example", episodes=(("One", "shared", PAGE), ("Two", "second", PAGE + "2")), *,
         publisher_id=""):
    items = "".join(f"<item><title>{title}</title><guid>{guid}</guid><link>{url}</link>"
                    '<enclosure type="audio/mpeg" url="https://audio.example/do-not-fetch.mp3"/></item>'
                    for title, guid, url in episodes)
    channel = "<channel>"
    if publisher_id:
        channel = ('<channel xmlns:podcast="https://podcastindex.org/namespace/1.0">'
                   f"<podcast:guid>{publisher_id}</podcast:guid>")
    return Route(200, {"content-type": "application/rss+xml"},
                 f"<rss>{channel}<title>{name}</title>{items}</channel></rss>")


def hit(name="Example", number=1, url=FEED):
    return {"collectionId": number, "collectionName": name, "feedUrl": url}


def guess(name="Example", score=0.95, show=None, url=None):
    return Hypothesis(name=name, confidence=score, show_hint=show, url=url,
                      method="context", reason="Possible match")
