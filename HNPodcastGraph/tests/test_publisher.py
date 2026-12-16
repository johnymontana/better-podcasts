"""Publisher HTTP requests and frozen observations, using offline routes."""

import pytest

from hn_podcast_graph import _publisher
from .support import FEED, PAGE, Route


def test_recorded_redirect_limit_and_replay(network, tmp_path):
    routes, _, visits = network
    for hop in range(4):
        url = PAGE + "1" * hop
        routes[url] = Route(302, {"Location": url + "1"}, "")
    client = _publisher.Client.live(tmp_path)
    checks = []
    assert client.get(PAGE, checks) is None
    assert len(visits) == 4 and "excessive" in checks[-1].reason
    replay = []
    assert _publisher.Client.reviewed(tmp_path, checks).get(PAGE, replay) is None
    assert replay == checks
    assert len(visits) == 4


def test_review_attests_once_per_url_with_distinct_reasons(network, tmp_path, monkeypatch):
    routes, _, visits = network
    routes[PAGE] = Route(301, {"Location": FEED}, "")
    checks = []
    record = _publisher.Client.live(tmp_path).get(PAGE, checks)
    checks.extend([record.check("verified", "Show"), record.check("verified", "Episode")])
    reads = []
    read = _publisher.Client.read

    def counted(client, url):
        reads.append(url)
        return read(client, url)

    monkeypatch.setattr(_publisher.Client, "read", counted)
    client = _publisher.Client.reviewed(tmp_path, checks)
    assert client.request is None and visits == [PAGE, FEED]
    assert sorted(reads) == sorted({c.url for c in checks})


def test_terminal_http_error_ignores_retry_after(network, tmp_path, monkeypatch):
    routes, _, visits = network
    routes[FEED] = Route(404, {"Retry-After": "9"}, "")
    monkeypatch.setattr(_publisher, "_retry_after", lambda header: pytest.fail("parsed retry header"))
    monkeypatch.setattr(_publisher.time, "sleep", lambda delay: pytest.fail("unexpected wait"))
    result = _publisher.Client.live(tmp_path).read(FEED)
    assert result.status == 404 and visits == [FEED]
    assert _publisher.Client(tmp_path).read(FEED) == result


@pytest.mark.parametrize("status, after, waits", [
    (429, "7", [7]), (503, "", [1]), (500, "0", [1]), (500, "30", [30]), (429, "31", []),
])
def test_http_retry_and_frozen_failure(network, tmp_path, monkeypatch, status, after, waits):
    routes, _, visits = network
    routes[FEED] = Route(status, {"Retry-After": after}, "")
    delays = []
    monkeypatch.setattr(_publisher.time, "monotonic", lambda: 100.)
    monkeypatch.setattr(_publisher.time, "sleep", delays.append)
    client = _publisher.Client.live(tmp_path)
    result = client.read(FEED)
    assert result.status == status
    assert _publisher.Client(tmp_path).read(FEED) == result
    assert visits == [FEED] * (1 + len(waits))
    assert delays == waits


def test_retry_transport_error_but_never_denied_destination(network, tmp_path, monkeypatch):
    lookups, waits = [], []

    def lookup(host, *args, **kwargs):
        lookups.append(host)
        if host == "internal.example":
            return [(0, 0, 0, "", ("127.0.0.1", 443))]
        raise TimeoutError()

    monkeypatch.setattr(_publisher.socket, "getaddrinfo", lookup)
    monkeypatch.setattr(_publisher.time, "monotonic", lambda: 100.)
    monkeypatch.setattr(_publisher.time, "sleep", waits.append)
    client = _publisher.Client.live(tmp_path)
    assert client.read(FEED).error == "TimeoutError"
    assert client.read("https://internal.example/").error == "Non-public destination"
    assert lookups == ["publisher.example", "publisher.example", "internal.example"]
    assert waits == [1]


@pytest.mark.parametrize("location", [PAGE, "http://unsafe.example/"])
def test_rejected_redirect_is_attested_offline(network, tmp_path, location):
    routes, _, visits = network
    routes[PAGE] = Route(302, {"Location": location}, "")
    checks = []
    assert _publisher.Client.live(tmp_path).get(PAGE, checks) is None
    assert [(c.outcome, c.reason) for c in checks] == [
        ("failed", "HTTP 302. Invalid, repeated or excessive redirect"),
    ]
    replay = []
    assert _publisher.Client.reviewed(tmp_path, checks).get(PAGE, replay) is None
    assert replay == checks and visits == [PAGE]
