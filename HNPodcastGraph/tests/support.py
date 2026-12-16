"""Synthetic SDK and publisher response builders."""

import json
from dataclasses import dataclass
from types import SimpleNamespace

import httpx

from hn_podcast_graph.contracts import Hypothesis


def response(*mentions, raw=None, report_usage=True):
    content = json.dumps({"mentions": mentions}) if raw is None else raw
    usage = SimpleNamespace(prompt_tokens=200, completion_tokens=20, total_tokens=220)
    choice = SimpleNamespace(message=SimpleNamespace(content=content))
    return SimpleNamespace(choices=[choice], usage=usage if report_usage else None)


def responses(results):
    return [
        response(*(m.model_dump(exclude={"start", "end"}) | {"occurrence": 0} for m in result.mentions))
        for result in results if result.status == "ok"
    ]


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
