"""Offline provider and publisher transports shared by the study tests."""

import json
from contextlib import contextmanager
from unittest.mock import AsyncMock
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest
from openai.resources.chat.completions import AsyncCompletions

from hn_podcast_graph import _publisher
from .support import FEED, Route, feed, hit


@pytest.fixture
def provider(monkeypatch):
    monkeypatch.setenv("OPENAI_API_KEY", "synthetic-private-key")
    monkeypatch.setenv("OPENAI_BASE_URL", "https://fixture.invalid/v1")
    mock = AsyncMock()
    monkeypatch.setattr(AsyncCompletions, "create", mock)
    return mock


@pytest.fixture
def network(monkeypatch):
    routes = {FEED: feed()}
    directory = {"example": [hit()]}
    visits = []

    @contextmanager
    def stream(client, method, url, *, headers, extensions):
        assert method == "GET"
        assert url.host == "1.1.1.1" and extensions["sni_hostname"] == headers["Host"]
        assert not client.follow_redirects
        original = str(url.copy_with(host=headers["Host"]))
        visits.append(original)
        if headers["Host"] == "itunes.apple.com":
            query = parse_qs(urlsplit(original).query)
            key = (query.get("term") or query["id"])[0]
            route = Route(200, {"content-type": "application/json"},
                          json.dumps({"results": directory.get(key, [])}))
        else:
            route = routes[original]
        yield route.response()

    def lookup(host, *args, **kwargs):
        ip = "127.0.0.1" if host == "internal.example" else "1.1.1.1"
        return [(0, 0, 0, "", (ip, 443))]

    monkeypatch.setattr(_publisher.socket, "getaddrinfo", lookup)
    monkeypatch.setattr(httpx.Client, "stream", stream)
    monkeypatch.setattr(_publisher.time, "sleep", lambda seconds: None)
    return routes, directory, visits
