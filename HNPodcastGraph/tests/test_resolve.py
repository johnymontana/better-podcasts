"""All publisher observations in this suite are synthetic, including failures."""

import gzip
import hashlib
import json
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from urllib.parse import parse_qs, urlsplit

import httpx
import pytest

from hn_podcast_graph import _publisher, resolve as resolver
from hn_podcast_graph.contracts import (
    Addition, Capture, Correction, Extraction, Hypothesis, Link, Mention, Revision, stable_id,
)
from hn_podcast_graph.resolve import resolve


FEED = "https://publisher.example/feed"
PAGE = "https://publisher.example/episode"
STORY = Path(__file__).parent / "fixtures" / "capture.json"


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


def source(*specs):
    capture = Capture.model_validate_json(STORY.read_bytes())
    capture.items = capture.items[:1]
    root = capture.items[0]
    root.text = ""
    root.links = []
    mentions = []
    for quote, kind, hypotheses, link in specs:
        start = len(root.text)
        root.text += quote
        end = len(root.text)
        root.text += " "
        if link:
            root.links.append(Link(start=start, end=end, url=link))
        mentions.append(Mention(start=start, end=end, kind=kind, quote=quote,
                                stance="positive", hypotheses=hypotheses, context_ids=[]))
    return capture, [Extraction(hn_id=root.hn_id, status="ok", mentions=mentions)]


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


def candidate_target(result, index=0):
    return next(t for t in result.targets if t.id == result.candidates[index].target_id)


def test_supplied_alias_rss_redirect_directory_identity_and_replay(tmp_path, network, monkeypatch):
    routes, _, visits = network
    alias = "https://publisher.example/alias"
    routes[alias] = html('<html><link rel="alternate" type="application/rss+xml" href="/old"></html>')
    routes["https://publisher.example/old"] = Route(301, {"Location": "/feed"}, "")
    args = source(("Ex", "show", [guess("Ex")], alias),
                  ("Example", "show", [guess()], None))
    result = resolve(*args, tmp_path)
    assert len(result.targets) == 1
    assert all(c.headline for c in result.candidates)
    assert result.targets[0].id == stable_id("show", "apple", "1")
    assert any("301" in c.reason for c in result.targets[0].checks)
    assert any(c.url == FEED and c.digest and c.retrieved_at.utcoffset().total_seconds() == 0
               and c.outcome == "verified" for c in result.targets[0].checks)
    assert visits.count(FEED) == 1
    assert len([v for v in visits if "itunes.apple.com" in v]) == 1
    monkeypatch.setattr(_publisher.socket, "getaddrinfo", lambda *a, **kw: pytest.fail("network"))
    assert resolve(*args, tmp_path, replay=True) == resolve(*args, tmp_path) == result
    path = next((tmp_path / "resolve").glob("*.json.gz"))
    path.unlink()
    with pytest.raises(ValueError, match="Missing frozen"):
        resolve(*args, tmp_path, replay=True)


def test_parent_initialism_and_exact_title(network, tmp_path):
    routes, directory, _ = network
    routes[FEED] = feed("Example Weekly")
    directory["example weekly"] = [hit("Example Weekly")]
    capture, results = source(("Example Weekly", "show", [guess("Example Weekly")], None))
    root = capture.items[0]
    reply = root.model_copy(update={"hn_id": 2, "parent_id": 1, "text": "EW"})
    capture.items.append(reply)
    mention = results[0].mentions[0].model_copy(update={"quote": "EW", "end": 2, "context_ids": [1]})
    results.append(Extraction(hn_id=2, status="ok", mentions=[mention]))
    result = resolve(capture, results, tmp_path)
    assert len(result.targets) == 1
    assert all(c.headline for c in result.candidates)


def test_same_title_conflict_and_directory_link(network, tmp_path):
    routes, directory, _ = network
    other = FEED + "2"
    directory["example"] += [hit(number=2, url=other)]
    directory["2"] = [hit(number=2, url=other)]
    routes[other] = feed()
    result = resolve(*source(("Example", "show", [guess()], None),
                             ("Example", "show", [guess()], FEED),
                             ("Example", "show", [guess()], "https://podcasts.apple.com/us/id2")),
                     tmp_path)
    first, second, third = result.candidates
    assert first.status == "ambiguous" and not first.broader
    assert first.target_id == stable_id("provisional", first.mention_id, 0)
    assert {c.url for c in candidate_target(result).checks} >= {FEED, other}
    assert second.target_id == stable_id("show", "apple", "1")
    assert third.target_id == stable_id("show", "apple", "2")
    assert second.headline and third.headline


def test_show_scoped_guid_titles_and_series(network, tmp_path):
    routes, directory, _ = network
    routes[FEED + "2"] = feed("Other")
    directory["other"] = [hit("Other", 2, FEED + "2")]
    result = resolve(*source(("One", "episode", [guess("One", show="Example")], None),
                             ("One", "episode", [guess("One", show="Other")], None),
                             ("Parts I–V", "series", [guess("Parts I–V", show="Other")], None)),
                     tmp_path)
    episodes = [t for t in result.targets if t.kind == "episode"]
    assert len(episodes) == len({e.show_id for e in episodes}) == 2
    assert all(e.id == stable_id("episode", e.show_id, "guid", "shared") for e in episodes)
    assert all(c.headline for c in result.candidates[:2])
    assert not result.candidates[2].broader and candidate_target(result, 2).kind == "show"


def test_two_real_alternatives_and_revision_bound_correction(network, tmp_path):
    args = source(("interview", "episode", [guess("One", .55, "Example"), guess("Two", .45, "Example")], None))
    before = args[1][0].model_dump_json()
    initial = resolve(*args, tmp_path)
    assert len({c.target_id for c in initial.candidates}) == 2
    assert all(c.status == "ambiguous" and not c.broader for c in initial.candidates)
    assert all(any(c.outcome == "verified" for c in t.checks) for t in initial.targets)
    change = Correction(mention_id=initial.candidates[0].mention_id, hypothesis_index=1,
                        reason="Specific guest named in parent", stance="neutral")
    revised = resolve(*args, tmp_path, corrections=[change])
    assert revised.candidates[0].status == "rejected" and revised.candidates[1].headline
    assert revised.corrections == [change] and args[1][0].model_dump_json() == before
    assert resolve(*args, tmp_path, replay=True) == revised
    excluded = change.model_copy(update={"hypothesis_index": None})
    assert all(c.status == "rejected" for c in resolve(
        *args, tmp_path, corrections=[excluded], replay=True,
    ).candidates)
    for invalid in ([change, change], [change.model_copy(update={"mention_id": "stale"})],
                    [change.model_copy(update={"hypothesis_index": 2})]):
        with pytest.raises(ValueError, match="correction"):
            resolve(*args, tmp_path, corrections=invalid)
    args[1][0].mentions[0].hypotheses.reverse()
    with pytest.raises(ValueError, match="revision"):
        resolve(*args, tmp_path, corrections=[change])


def test_sealed_binding_and_missing_metadata(network, tmp_path, monkeypatch):
    args = source(("Example", "show", [guess()], None))
    initial = resolve(*args, tmp_path)
    binding = tmp_path / "resolve/revision.json"
    saved = binding.read_bytes()
    (tmp_path / "manifest.json").write_text(json.dumps({"correction_digest": hashlib.sha256(b"[]").hexdigest()}))
    monkeypatch.setattr(_publisher, "_request", lambda url: pytest.fail("publisher request"))
    excluded = Correction(mention_id=initial.candidates[0].mention_id,
                          hypothesis_index=None, reason="Preview only")
    preview = resolver.resolve_frozen(*args, tmp_path, corrections=[excluded])
    assert preview.candidates[0].status == "rejected"
    assert resolve(*args, tmp_path, replay=False) == resolver.resolve_original(*args, tmp_path) == initial
    with pytest.raises(ValueError, match="sealed"):
        resolver.resolve_live(*args, tmp_path, corrections=[])
    assert binding.read_bytes() == saved
    binding.unlink()
    with pytest.raises(ValueError, match="Missing resolver revision"):
        resolve(*args, tmp_path)
    assert not binding.exists()
    for invalid in (b"{}", json.dumps(dict(json.loads(saved), revision="stale")).encode()):
        binding.write_bytes(invalid)
        with pytest.raises(ValueError):
            resolve(*args, tmp_path)
        assert binding.read_bytes() == invalid
    binding.write_bytes(saved)
    next(binding.parent.glob("*.json.gz")).unlink()
    with pytest.raises(ValueError, match="Missing frozen"):
        resolve(*args, tmp_path, replay=False)


def test_broader_separates_scores_from_publisher_checks(network, tmp_path):
    result = resolve(*source(("Example", "show", [guess(score=.74)], None),
                             ("vague description", "show", [guess()], None),
                             ("Example", "show", [guess(score=.1)], None),
                             ("interview", "episode", [guess("One", .8, "Example"),
                                                       guess("Two", .2, "Example")], None)),
                     tmp_path)
    assert not any(c.headline for c in result.candidates)
    assert [c.broader for c in result.candidates] == [True, True, False, True, False]


def test_short_archive_publisher_page_or_inconclusive(network, tmp_path):
    routes, directory, _ = network
    old = PAGE + "-old"
    routes[old] = html(f"""<html><link rel="canonical" href="{old}">
        <meta property="og:title" content="Old interview">
        <audio src="https://audio.example/old.mp3"></audio>
        <a href="https://podcasts.apple.com/us/id1">Podcast</a></html>""")
    directory["1"] = [hit()]
    result = resolve(*source(("interview", "episode", [guess("Old interview", show="Example")], old),
                             ("Old interview", "episode", [guess("Old interview", show="Example")], None)),
                     tmp_path)
    episode = candidate_target(result)
    assert episode.id == stable_id("episode", episode.show_id, "url", old)
    assert result.candidates[0].headline and not result.candidates[1].broader
    assert any("archive" in c.reason for c in candidate_target(result, 1).checks)
    assert candidate_target(result, 1).show_id is None


def test_missing_feed_failed_lookup_and_unsupported_correction(network, tmp_path):
    routes, directory, visits = network
    directory["example"] = [hit(url=None)]
    directory["down"] = [hit("Down", 2)]
    routes[FEED] = Route(503, {}, "")
    args = source(("Example", "show", [guess()], None),
                  ("Unknown", "show", [guess("Unknown")], None),
                  ("Down", "show", [guess("Down")], None))
    result = resolve(*args, tmp_path)
    assert all(c.status == "provisional" for c in result.candidates)
    assert "no HTTPS feed" in candidate_target(result).checks[0].reason
    assert "No matching" in candidate_target(result, 1).checks[0].reason
    assert any(c.outcome == "failed" and "503" in c.reason for c in candidate_target(result, 2).checks)
    assert visits.count(FEED) == 2
    change = Correction(mention_id=result.candidates[0].mention_id, hypothesis_index=0, reason="Guess")
    corrected = resolve(*args, tmp_path, corrections=[change], replay=True)
    assert not any(c.broader for c in corrected.candidates)


def test_no_public_feed_but_explicit_publisher_series(network, tmp_path):
    routes, directory, _ = network
    directory.clear()
    routes[PAGE] = html("""<html><script type="application/ld+json">
        {"@type":"PodcastSeries", "name":"Example"}</script></html>""")
    result = resolve(*source(("Example", "show", [guess()], PAGE)), tmp_path)
    assert result.candidates[0].target_id == stable_id("show", "page", PAGE)
    assert result.candidates[0].headline


def test_only_captured_links_and_bounded_public_metadata(network, tmp_path):
    routes, directory, visits = network
    directory.clear()
    routes[PAGE] = Route(302, {"Location": "https://internal.example/"}, "")
    routes[FEED] = Route(200, {"content-type": "audio/mpeg"}, "do not read")
    oversized = {"content-length": str(_publisher.MAX_BYTES + 1), "content-type": "application/rss+xml"}
    routes[FEED + "2"] = Route(200, oversized, "too big")
    routes[FEED + "3"] = Route(302, {"Location": FEED + "3"}, "")
    routes[FEED + "4"] = Route(200, {"content-type": "application/rss+xml"},
                                '<!DOCTYPE rss [<!ENTITY x "unsafe">]><rss>&x;</rss>')
    args = source(*[("Example", "show", [guess(url="https://invented.example/")], url)
                    for url in [None, PAGE, FEED, FEED + "2", FEED + "3", FEED + "4",
                                "https://audio.example/music.mp3", "http://unsafe.example/"]])
    result = resolve(*args, tmp_path)
    assert not any(c.broader for c in result.candidates)
    assert len(visits) == 6
    assert len([c for t in result.targets for c in t.checks if c.outcome == "failed"]) == 5
    for path in (tmp_path / "resolve").glob("*.json.gz"):
        record = _publisher.Observation.model_validate_json(gzip.decompress(path.read_bytes()))
        assert record.body not in (b"do not read", b"too big")


def test_conflicting_same_title_with_missing_feed_is_not_a_match(network, tmp_path):
    _, directory, _ = network
    directory["example"].append(hit(number=2, url=None))
    result = resolve(*source(("Example", "show", [guess()], None)), tmp_path)
    assert result.candidates[0].status == "ambiguous"
    assert not result.candidates[0].headline
    assert any("Competing" in c.reason for c in candidate_target(result).checks)


def test_episode_urls_disambiguate_same_titles_and_feed_identity_is_stable(network, tmp_path):
    routes, directory, _ = network
    directory.clear()
    episodes = (("Interview", "a", PAGE), ("Interview", "b", PAGE + "2"))
    routes[FEED] = feed(episodes=episodes, publisher_id="publisher-42")
    routes[PAGE] = html(f'<html><link rel="alternate" type="application/rss+xml" href="{FEED}"></html>')
    result = resolve(*source(("Interview", "episode", [guess("Interview", show="Example")], FEED),
                             ("Interview", "episode", [guess("Interview", show="Example")], PAGE)),
                     tmp_path)
    show = stable_id("show", "podcast:guid", "publisher-42")
    assert result.candidates[0].status == "ambiguous"
    assert result.candidates[1].target_id == stable_id("episode", show, "guid", "a")
    assert result.candidates[1].headline


def test_reject_unrelated_page_even_if_it_advertises_real_show(network, tmp_path):
    routes, directory, _ = network
    directory["1"] = [hit()]
    site = "https://other.example/"
    routes[site] = html("""<html><meta property="og:title" content="Interview">
        <audio></audio><a href="https://podcasts.apple.com/us/id1">Example</a></html>""")
    result = resolve(*source(("Interview", "episode", [guess("Interview", show="Example")], site)),
                     tmp_path)
    assert result.candidates[0].status == "provisional"
    assert candidate_target(result).show_id is None


def test_failure_and_retry_after_are_frozen(network, tmp_path):
    routes, directory, visits = network
    routes[FEED] = Route(429, {"retry-after": "300"}, "")
    directory["timeout"] = [hit("Timeout", 11, PAGE)]
    args = source(("Example", "show", [guess()], None), ("Timeout", "show", [guess("Timeout")], None))
    result = resolve(*args, tmp_path)
    assert visits.count(FEED) == 1 and PAGE not in visits
    assert any("429" in c.reason for c in candidate_target(result).checks)
    assert any("Retry-After" in c.reason for c in candidate_target(result, 1).checks)
    assert resolve(*args, tmp_path, replay=True) == result


def test_conflicting_publisher_identifiers_stay_provisional(network, tmp_path):
    routes, directory, _ = network
    directory["example"] = [hit(), hit(url=FEED + "2")]
    for url, guid in [(FEED, "old"), (FEED + "2", "new")]:
        routes[url] = feed(publisher_id=guid)
    result = resolve(*source(("Example", "show", [guess()], None)), tmp_path)
    assert result.candidates[0].status == "ambiguous"
    assert not result.candidates[0].broader
    reasons = [c.reason for c in candidate_target(result).checks]
    assert all(any(guid in reason for reason in reasons) for guid in ("old", "new"))


def test_whole_title_and_frozen_reviewed_span(network, tmp_path, monkeypatch):
    capture, results = source(("Example for Gardeners", "show", [guess()], None),
                              ("EXAMPLE!", "show", [guess()], None))
    initial = resolve(capture, results, tmp_path)
    assert [(c.headline, c.broader) for c in initial.candidates] == [(False, True), (True, True)]
    assert len(initial.targets) == 1
    monkeypatch.setattr(_publisher, "_request", lambda *a: pytest.fail("network"))
    reviewed = results[0].model_copy(deep=True)
    reviewed.mentions[0].quote = "Example"
    reviewed.mentions[0].end = 7
    revised = resolver.resolve_frozen(capture, [reviewed], tmp_path)
    assert all(c.headline for c in revised.candidates)
    assert revised.targets == initial.targets
    assert resolve(capture, results, tmp_path, replay=True) == initial
    reviewed.mentions[0].hypotheses = [guess("Unobserved")]
    with pytest.raises(ValueError, match="Missing frozen"):
        resolver.resolve_frozen(capture, [reviewed], tmp_path)


def test_cross_promotion_keeps_independent_page_and_stable_evidence(network, tmp_path):
    routes, directory, _ = network
    directory["1"] = [hit()]
    routes[PAGE] = html("""<html><script type="application/ld+json">
        {"@type":"PodcastSeries","name":"Gardeners"}</script>
        <a href="https://podcasts.apple.com/us/id1">Also try Example</a></html>""")
    capture, results = source(("Gardeners", "show", [guess("Gardeners")], PAGE),
                              ("Example", "show", [guess()], None),
                              ("Ex", "show", [guess("Ex")], PAGE + "-alias"))
    routes[PAGE + "-alias"] = html(f"""<html><script type="application/ld+json">
        {{"@type":"PodcastSeries","name":"Example"}}</script>
        <a href="https://podcasts.apple.com/us/id1">Listen</a>
        <link rel="alternate" type="application/rss+xml" href="{FEED}"></html>""")
    initial = resolve(capture, results, tmp_path)
    page, show, alias = initial.candidates
    assert page.target_id == stable_id("show", "page", PAGE)
    assert show.target_id == alias.target_id == stable_id("show", "apple", "1")
    assert all(c.headline and c.broader for c in initial.candidates)
    assert candidate_target(initial).name == "Gardeners"
    assert candidate_target(initial, 1).name == "Example"
    assert any(c.url == FEED and c.outcome == "inconclusive" and "Example" in c.reason
               for c in candidate_target(initial).checks)
    results[0].mentions.reverse()
    reversed_result = resolver.resolve_frozen(capture, results, tmp_path)
    assert reversed_result.candidates == initial.candidates[::-1]
    assert reversed_result.targets == initial.targets


def test_series_rejects_conflicting_rss_alternate_on_frozen_review(network, tmp_path, monkeypatch):
    routes, _, _ = network
    routes[PAGE] = html(f"""<html><script type="application/ld+json">
        {{"@type":"PodcastSeries","name":"Gardeners"}}</script>
        <link rel="alternate" type="application/rss+xml" href="{FEED}"></html>""")
    capture, results = source(("Gardeners", "show", [guess()], PAGE),
                              ("this show", "show", [guess("Gardeners")], PAGE))
    added = results[0].mentions.pop()
    baseline = resolve(capture, results, tmp_path)
    gardeners = candidate_target(baseline)
    assert gardeners.id == stable_id("show", "page", PAGE)
    assert gardeners.name == "Gardeners" and baseline.candidates[0].headline
    assert any("term=gardeners" in c.url for c in gardeners.checks)
    digest = hashlib.sha256(routes[FEED].body.encode()).hexdigest()
    assert any(c.url == FEED and c.digest == digest and "Example" in c.reason
               and c.outcome == "inconclusive" for c in gardeners.checks)

    monkeypatch.setattr(_publisher, "_request", lambda *a: pytest.fail("network"))
    assert resolve(capture, results, tmp_path, replay=True) == baseline
    assert resolver.resolve_frozen(capture, results, tmp_path) == baseline
    review = Revision(capture_digest=capture.digest, normalization=capture.normalization,
                      baseline_digest="a" * 64,
                      additions=[Addition(hn_id=1, mention=added, reason="Missed link")])
    revised = resolve(capture, results, tmp_path, replay=True, baseline=baseline, corrections=review)
    assert revised == resolver.resolve_reviewed(capture, results, tmp_path, review=review, baseline=baseline)
    assert revised.targets == [gardeners]
    assert all(c.target_id == gardeners.id and c.headline and c.broader for c in revised.candidates)


def test_matching_series_alternate_and_author_feed_share_identity(network, tmp_path):
    routes, _, _ = network
    routes[PAGE] = html(f"""<html><script type="application/ld+json">
        {{"@type":"PodcastSeries","name":"EXAMPLE!"}}</script>
        <link rel="alternate" type="application/rss+xml" href="{FEED}"></html>""")
    args = source(("their site", "show", [guess("Ex")], PAGE),
                  ("their feed", "show", [guess("Ex")], FEED))
    result = resolve(*args, tmp_path)
    assert len(result.targets) == 1
    assert result.targets[0].id == stable_id("show", "apple", "1")
    assert all(c.headline and c.broader for c in result.candidates)
    assert resolver.resolve_frozen(*args, tmp_path) == result


def test_conflicting_publisher_guids_across_mentions(network, tmp_path):
    routes, directory, _ = network
    for name, url, guid in [("Example", FEED, "old"), ("Changed", FEED + "2", "new")]:
        directory[name.lower()] = [hit(name, 1, url)]
        routes[url] = feed(name, publisher_id=guid)
    capture, results = source(("Example", "show", [guess()], None),
                              ("Changed", "show", [guess("Changed")], None))
    result = resolve(capture, results, tmp_path)
    for i, candidate in enumerate(result.candidates):
        target = candidate_target(result, i)
        assert candidate.status == "ambiguous" and not candidate.broader
        assert target.id == stable_id("provisional", candidate.mention_id, 0)
        assert {c.url for c in target.checks} >= {FEED, FEED + "2"}
        assert all(c.outcome != "verified" for c in target.checks)


def test_review_cannot_promote_competing_frozen_episode(network, tmp_path):
    routes, directory, _ = network
    directory["example"].append(hit(number=2, url=FEED + "2"))
    routes[FEED + "2"] = feed()
    capture, results = source(("Example", "show", [guess()], None),
                              ("One", "episode", [guess("One", show="Example")], None))
    added = results[0].mentions.pop()
    baseline = resolve(capture, results, tmp_path)
    choice = Correction(mention_id=capture.mention_id(1, added), hypothesis_index=0, reason="Review")
    review = Revision(capture_digest=capture.digest, normalization=capture.normalization,
                      baseline_digest="a" * 64, corrections=[choice],
                      additions=[Addition(hn_id=1, mention=added, reason="Omission")])
    result = resolve(capture, results, tmp_path, replay=True, baseline=baseline, corrections=review)
    candidate = result.candidates[-1]
    assert candidate.status == "ambiguous" and not candidate.headline and not candidate.broader
    assert candidate.support_note == "Competing publisher matches"
    assert candidate_target(result, 1).show_id is None
    assert candidate.target_id == stable_id("provisional", choice.mention_id, 0)
    with pytest.raises(ValueError, match="URL"):
        added.hypotheses[0].url = "https://foreign.example/"
        resolve(capture, results, tmp_path, replay=True, baseline=baseline, corrections=review)


def test_eligibility_uses_local_name_and_link_before_merging(network, tmp_path):
    routes, directory, _ = network
    routes[FEED + "2"] = feed("Renamed")
    directory["renamed"] = [hit("Renamed", 1, FEED + "2")]
    capture, results = source(("Example", "show", [guess(score=.90)], None),
                              ("Example", "show", [guess("Renamed")], None),
                              ("this", "show", [guess()], FEED),
                              ("this", "show", [guess(url=FEED)], None))
    result = resolver.resolve_live(capture, results, tmp_path)
    assert len(result.targets) == 1 and result.targets[0].name == "Example"
    assert [c.headline for c in result.candidates] == [True, False, True, False]
    assert all(c.broader for c in result.candidates)
    results[0].mentions.reverse()
    reversed_result = resolver.resolve_frozen(capture, results, tmp_path)
    assert reversed_result.candidates == result.candidates[::-1]
    assert reversed_result.targets == result.targets


def test_verified_checks_for_display_do_not_supply_local_support(network, tmp_path):
    args = source(("Example", "show", [guess()], None))
    result = resolve(*args, tmp_path)
    mention = args[1][0].mentions[0]
    choice = Correction(mention_id=result.candidates[0].mention_id, hypothesis_index=0,
                        reason="Cannot resolve a missing or competing identity")
    target = candidate_target(result)
    assert any(c.outcome == "verified" for c in target.checks)
    for support, expected in (("missing", "provisional"), ("competing", "ambiguous")):
        decision = resolver._PublisherDecision(target, support)
        outcome = resolver._eligibility(decision, mention, 0, True, [], choice)
        assert outcome.value == (expected, False, False)


def test_exact_broader_cutoffs_and_competition(network, tmp_path):
    args = source(("Example", "show", [guess(score=.649)], None),
                  ("Example", "show", [guess(score=.65), guess(score=.50)], None),
                  ("Example", "show", [guess(score=.65), guess(score=.51)], None),
                  ("Example", "show", [guess(score=.95), guess(score=.95)], None))
    result = resolve(*args, tmp_path)
    assert all(c.status == "ambiguous" and not c.headline for c in result.candidates)
    assert [c.broader for c in result.candidates] == [False, True, False, False, False, False, False]


def test_recorded_redirect_limit_and_replay(tmp_path, monkeypatch):
    capture = Capture.model_validate_json(STORY.read_bytes())
    visits = []

    def recorded(url):
        visits.append(url)
        return _publisher.Observation(url=url, retrieved_at=capture.started_at, status=302,
                                      location=url + "1"), 0

    monkeypatch.setattr(_publisher.time, "sleep", lambda seconds: None)
    client = _publisher.Client(tmp_path, request=recorded)
    checks = []
    assert client.get(PAGE, checks) is None
    assert len(visits) == 4 and "excessive" in checks[-1].reason
    assert _publisher.Client(tmp_path).get(PAGE, []) is None
    assert len(visits) == 4


def test_review_ignores_unattested_cached_feed_and_requires_baseline(network, tmp_path, monkeypatch):
    routes, _, _ = network
    other = FEED + "2"
    routes[other] = feed("Other")
    capture, results = source(("Example", "show", [guess()], None),
                              ("Other", "show", [guess("Other")], other))
    added = results[0].mentions.pop()
    baseline = resolver.resolve_live(capture, results, tmp_path)
    folder = tmp_path / "resolve"
    # A leftover observation from a different lookup cannot support this revision.
    assert _publisher.Client.live(folder).get(other, [])
    review = Revision(capture_digest=capture.digest, normalization=capture.normalization,
                      baseline_digest="a" * 64,
                      additions=[Addition(hn_id=1, mention=added, reason="Missed link")])
    monkeypatch.setattr(_publisher, "_request", lambda url: pytest.fail("publisher request"))
    result = resolver.resolve_reviewed(capture, results, tmp_path, review=review, baseline=baseline)
    assert result.candidates[-1].status == "provisional"
    assert result.candidates[-1].support_note and not candidate_target(result, 1).checks
    (folder / (hashlib.sha256(FEED.encode()).hexdigest() + ".json.gz")).unlink()
    with pytest.raises(ValueError, match="Missing frozen"):
        resolver.resolve_reviewed(capture, results, tmp_path, review=review, baseline=baseline)
