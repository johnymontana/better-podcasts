import hashlib
import json
from pathlib import Path

import httpx
import pytest

from hn_podcast_graph import capture as hn


@pytest.fixture
def items():
    raw = json.loads((Path(__file__).parent / "fixtures/items.json").read_text())
    root = raw.pop("1")
    root["id"] = hn.ROOT
    for reply in raw.values():
        if reply["parent"] == 1:
            reply["parent"] = hn.ROOT
    return {hn.ROOT: root, **{int(k): v for k, v in raw.items()}}


def run(tmp_path, items, calls, *, replay=False, intercept=None):
    def respond(request):
        hn_id = int(request.url.path.split("/")[-1].split(".")[0])
        assert str(request.url) == f"https://hacker-news.firebaseio.com/v0/item/{hn_id}.json"
        calls.append(hn_id)
        if intercept and (response := intercept(hn_id)) is not None:
            return response
        if items[hn_id] is None:
            return httpx.Response(200, content=b"null")
        return httpx.Response(200, json=items[hn_id])

    return hn.capture(tmp_path, transport=httpx.MockTransport(respond), replay=replay)


def manifest(tmp_path):
    return json.loads((tmp_path / "capture/manifest.json").read_bytes())


def test_capture_order_states_offsets_and_replay(tmp_path, items):
    title = "Ask HN: 🎧 &amp; shows?"
    body = 'One<p>Two <a href="https://a.example/?a=1&amp;b=2"><i>A</i> &#x26; B</a>.'
    items[hn.ROOT].update(title=title, text=body)
    items[2]["text"] = "Try https://a.example/show and https://b.example/."
    del items[2]["by"]
    items[3] = None
    items[5]["text"] = " <p> "
    items[6]["dead"] = True
    calls = []
    result = run(tmp_path, items, calls)
    assert calls == [50876124, 2, 3, 4, 5, 6, 7, 8, 9, 50876124]
    assert result.source == "https://hacker-news.firebaseio.com/v0/item/50876124.json"
    assert [i.hn_id for i in result.items] == calls[:-1]
    assert [(i.parent_id, i.ordinal) for i in result.items] == [
        (None, 0), (hn.ROOT, 0), (hn.ROOT, 1), (hn.ROOT, 2), (hn.ROOT, 3),
        (hn.ROOT, 4), (6, 0), (hn.ROOT, 5), (8, 0),
    ]
    assert [i.state for i in result.items] == [
        "available", "available", "null", "available", "empty", "dead",
        "available", "deleted", "available",
    ]
    root = result.items[0]
    assert result.normalization == "hn-html-v1"
    assert root.text == "Ask HN: 🎧 & shows?\n\nOne\nTwo A & B."
    link, = root.links
    assert root.text[link.start:link.end] == "A & B"
    assert link.url == "https://a.example/?a=1&b=2"
    assert root.author == "Mod" and root.time == 1767225600
    assert [link.url for link in result.items[1].links] == [
        "https://a.example/show", "https://b.example/",
    ]
    assert result.items[1].author is None and result.items[5].author is None
    assert result.items[-1].author == "Eve"
    assert all(result.started_at <= i.retrieved_at <= result.ended_at for i in result.items)
    saved = manifest(tmp_path)
    assert saved["complete"] and saved["observed_descendants"] == 8
    assert saved["start_descendants"] == saved["end_descendants"] == 8
    assert saved["discrepancies"] == []
    assert saved["kids"][str(hn.ROOT)] == saved["end_kids"] == [2, 3, 4, 5, 6, 8]
    spans = saved["offsets"][str(hn.ROOT)]
    source = title + "\n\n" + body
    assert "".join(root.text[a:b] for a, b, _, _ in spans) == root.text
    assert [source[c:d] for a, b, c, d in spans if root.text[a:b] == "&"] == [
        "&amp;", "&#x26;",
    ]
    assert saved["end_digest"] == root.digest == hashlib.sha256(
        httpx.Response(200, json=items[hn.ROOT]).content
    ).hexdigest()
    assert saved.pop("digest") == result.digest == hashlib.sha256(
        json.dumps(saved, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
    calls.clear()
    assert run(tmp_path, items, calls, replay=True) == run(tmp_path, items, calls) == result
    assert calls == []


def test_root_drift_reported(tmp_path, items):
    calls = []

    def rerank(hn_id):
        if hn_id == hn.ROOT and len(calls) > 1:
            items[hn_id].update(descendants=10, kids=[3, 2, 4, 5, 6, 8])

    with pytest.warns(UserWarning) as warnings:
        result = run(tmp_path, items, calls, intercept=rerank)
    assert [str(w.message) for w in warnings] == manifest(tmp_path)["discrepancies"] == [
        "end advertised 10, observed 8 replies", "advertised descendants changed",
        "ordered root children changed",
    ]
    assert result.start_descendants == 8 and result.end_descendants == 10
    assert result.items[1].hn_id == 2 and result.end_kids[0] == 3


def test_new_child_at_close_requires_a_fresh_capture(tmp_path, items):
    calls = []

    def new_child(hn_id):
        if hn_id == hn.ROOT and len(calls) > 1:
            items[hn_id]["kids"].append(10)

    with pytest.raises(ValueError, match="new root children"):
        run(tmp_path, items, calls, intercept=new_child)
    assert not manifest(tmp_path)["complete"]
    assert manifest(tmp_path)["end_kids"][-1] == 10


@pytest.mark.parametrize("bad_id", [2, 6, hn.ROOT])
def test_duplicate_or_cycle_is_incomplete(tmp_path, items, bad_id):
    items[7]["kids"] = [bad_id]
    calls = []
    with pytest.raises(ValueError, match="duplicate or cyclic"):
        run(tmp_path, items, calls)
    assert calls == [hn.ROOT, 2, 3, 4, 5, 6, 7, 8, 9]
    assert not manifest(tmp_path)["complete"]


def test_wrong_parent_keeps_children_but_blocks_freeze(tmp_path, items):
    items[6]["parent"] = 4
    with pytest.raises(ValueError, match="wrong parent"):
        run(tmp_path, items, [])
    records = manifest(tmp_path)["items"]
    assert records[5]["state"] == "failed"
    assert records[6]["parent_id"] == 6 and records[6]["state"] == "available"


def test_interrupted_transient_and_failed_resume(tmp_path, items, monkeypatch):
    calls, delays = [], []
    monkeypatch.setattr(hn.time, "sleep", delays.append)

    def interrupt(hn_id):
        if hn_id == 2 and calls.count(2) == 1:
            return httpx.Response(429, headers={"Retry-After": "3"})
        if hn_id == 4:
            raise KeyboardInterrupt

    with pytest.raises(KeyboardInterrupt):
        run(tmp_path, items, calls, intercept=interrupt)
    assert calls == [hn.ROOT, 2, 2, 3, 4] and delays == [3]
    calls.clear()

    def timeout(hn_id):
        if hn_id == 4:
            raise httpx.ReadTimeout("timeout")

    with pytest.raises(ValueError, match="ReadTimeout"):
        run(tmp_path, items, calls, intercept=timeout)
    assert calls == [4, 4, 4, 5, 6, 7, 8, 9] and delays == [3, 1, 2]
    failed = manifest(tmp_path)["items"][3]
    assert failed["state"] == "failed" and failed["digest"] is None
    calls.clear()
    with pytest.raises(ValueError, match="incomplete"):
        run(tmp_path, items, calls, replay=True)
    assert calls == []
    result = run(tmp_path, items, calls)
    assert calls == [4, hn.ROOT] and result.items[3].state == "available"
    assert manifest(tmp_path)["complete"]


@pytest.mark.parametrize(("response", "reason"), [
    (httpx.Response(200, content=b"\xff"), "invalid UTF-8 response"),
    (httpx.Response(200, content=b""), "invalid HN JSON"),
    (httpx.Response(200, content=b"{"), "invalid HN JSON"),
    (httpx.Response(200, json={"id": 42}), "wrong HN item ID"),
    (httpx.Response(200, content=b"x" * (hn.MAX_BYTES + 1)), "capture limits"),
    (httpx.Response(403), "HTTP 403"),
])
def test_bad_response_is_not_unavailable(tmp_path, items, response, reason):
    calls = []
    with pytest.raises(ValueError, match=reason):
        run(tmp_path, items, calls, intercept=lambda key: response if key == 2 else None)
    assert calls.count(2) == 1
    assert manifest(tmp_path)["items"][1]["state"] == "failed"


@pytest.mark.parametrize("file", ["items/7.json", "end.json", "manifest.json"])
def test_corrupt_replay_never_refetches(tmp_path, items, file):
    run(tmp_path, items, [])
    path = tmp_path / "capture" / file
    record = json.loads(path.read_bytes())
    if file == "manifest.json":
        record["items"][1]["text"] += "new"
    else:
        record["body"] += " "
    path.write_text(json.dumps(record))
    calls = []
    with pytest.raises(ValueError, match="mismatch"):
        run(tmp_path, items, calls, replay=True)
    assert calls == []


@pytest.mark.parametrize("file", ["items/7.json", "end.json"])
def test_corrupt_checkpoint_aborts_resume(tmp_path, items, file):
    run(tmp_path, items, [])
    # Simulate an interruption just before the manifest was saved.
    directory = tmp_path / "capture"
    (directory / "manifest.json").unlink()
    path = directory / file
    record = json.loads(path.read_bytes())
    record["body"] += " "
    path.write_text(json.dumps(record))
    calls = []
    with pytest.raises(ValueError, match="^response hash mismatch"):
        run(tmp_path, items, calls)
    assert calls == []
    assert not (directory / "manifest.json").exists()


@pytest.mark.parametrize(("response", "reason"), [
    (httpx.Response(503, headers={"Retry-After": "120"}), "HTTP 503"),
    (httpx.Response(200, content=b"{"), "invalid HN JSON"),
    (httpx.Response(200, json={"id": 42}), "wrong HN item ID"),
])
def test_failed_closing_request_can_resume(tmp_path, items, response, reason):
    calls = []

    def fail_close(hn_id):
        if hn_id == hn.ROOT and len(calls) > 1:
            return response

    with pytest.raises(ValueError, match=f"incomplete capture.*closing request: {reason}"):
        run(tmp_path, items, calls, intercept=fail_close)
    assert not manifest(tmp_path)["complete"]
    assert not (tmp_path / "capture/end.json").exists()
    calls.clear()
    result = run(tmp_path, items, calls)
    assert calls == [hn.ROOT]
    assert run(tmp_path, items, [], replay=True) == result
