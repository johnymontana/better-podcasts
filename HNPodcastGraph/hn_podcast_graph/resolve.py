"""Resolve frozen hypotheses against public podcast metadata. See Resolution.md."""

import gzip
import hashlib
import ipaddress
import json
import re
import socket
import time
import unicodedata
from collections import defaultdict
from dataclasses import dataclass, field
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from pathlib import Path
from urllib.parse import urlencode, urljoin, urlsplit
from xml.etree.ElementTree import ParseError

import httpx
from bs4 import BeautifulSoup
from defusedxml import ElementTree
from defusedxml.common import DefusedXmlException
from pydantic import AwareDatetime, ConfigDict, TypeAdapter

from .contracts import (
    Candidate, Capture, Correction, Extraction, Hypothesis, Mention, PublisherCheck,
    Record, Resolution, Review, Revision, Target, stable_id, validate_extractions,
)

DIRECTORY = "itunes.apple.com"
MAX_BYTES = 8 * 1024 * 1024
AUDIO = re.compile(r"\.(mp3|m4[ab]|aac|ogg|opus|wav|flac)$", re.I)
MEDIA = re.compile(r"\.(mp3|mp4|m4[avb]|aac|ogg|opus|wav|flac|webm|mov|m3u8|pdf|zip)$", re.I)
REDIRECTS = {301, 302, 303, 307, 308}


def _url(value: str, base: str = "") -> str:
    """Permit ordinary HTTPS metadata URLs only, including after a redirect."""
    try:
        if not value or len(value) > 2048 or "\\" in value or not value.isprintable():
            return ""
        url = httpx.URL(urljoin(base, value)).copy_with(fragment=None)
        if (url.scheme != "https" or not url.host or url.userinfo or url.port
                or MEDIA.search(url.path.rstrip("/"))):
            return ""
        return str(url)
    except (ValueError, httpx.InvalidURL):
        return ""


class _Response(Record):
    model_config = ConfigDict(ser_json_bytes="base64", val_json_bytes="base64")
    url: str
    retrieved_at: AwareDatetime
    status: int | None = None
    location: str = ""
    error: str = ""
    body: bytes = b""
    digest: str | None = None

    def check(self, outcome: str, reason: str) -> PublisherCheck:
        prefix = f"HTTP {self.status}. " if self.status else ""
        return PublisherCheck(url=self.url, retrieved_at=self.retrieved_at, digest=self.digest,
                              outcome=outcome, reason=prefix + reason)


def _retry_after(header: str) -> float:
    if header.isdecimal() and len(header) <= 10:
        return int(header)
    try:
        return max(0, parsedate_to_datetime(header).timestamp() - time.time())
    except (TypeError, ValueError, OverflowError):
        return 0


def _request(url: str) -> tuple[_Response, float]:
    """Pin a public address for this one connection, retaining the TLS and HTTP host."""
    record = _Response(url=url, retrieved_at=datetime.now(UTC))
    try:
        original = httpx.URL(url)
        host = original.raw_host.decode("ascii")
        ips = [ipaddress.ip_address(row[4][0])
               for row in socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)]
        if not ips or any(not ip.is_global or ip.is_multicast for ip in ips):
            record.error = "Non-public destination"
            return record, 0
        ips.sort(key=lambda ip: ip.version)
        # A new client per hop prevents IP-based connection or cookie reuse across hosts.
        headers = {"Host": host, "Accept-Encoding": "identity",
                   "Accept": "text/html, application/rss+xml, application/xml, application/json, text/xml"}
        deadline = time.monotonic() + 25
        with httpx.Client(timeout=8, trust_env=False) as client, client.stream(
            "GET", original.copy_with(host=str(ips[0])), headers=headers,
            extensions={"sni_hostname": host},
        ) as response:
            record.status = response.status_code
            if record.status in REDIRECTS:
                record.location = _url(response.headers.get("location", ""), url)
                return record, 0
            if record.status != 200:
                record.error = "Metadata unavailable"
                return record, _retry_after(response.headers.get("retry-after", ""))
            mime = response.headers.get("content-type", "").split(";")[0].strip().lower()
            size = response.headers.get("content-length", "0")
            if (mime not in {"text/html", "text/plain", "text/xml", "text/javascript",
                             "application/json", "application/xml", "application/rss+xml",
                             "application/xhtml+xml", "application/atom+xml"}
                    or response.headers.get("content-encoding", "identity") != "identity"):
                record.error = "Unsupported metadata type or encoding"
            elif not size.isdecimal() or len(size) > 10 or int(size) > MAX_BYTES:
                record.error = "Metadata size limit"
            else:
                data = bytearray()
                for chunk in response.iter_raw():
                    if time.monotonic() > deadline or len(data) + len(chunk) > MAX_BYTES:
                        record.error = "Metadata time or size limit"
                        return record, 0
                    data.extend(chunk)
                record.body = bytes(data)
                record.digest = hashlib.sha256(record.body).hexdigest()
    except (OSError, httpx.HTTPError, ValueError) as error:
        record.error = type(error).__name__
    return record, 0


class _Web:
    """One serial resolver per run. Persist the terminal observation of every URL."""

    def __init__(self, folder: Path, replay: bool):
        self.folder = folder
        self.replay = replay
        self.next_visit: dict[str, float] = {}
        self.frozen: set[str] | None = None

    def bind(self, baseline: Resolution) -> None:
        """Only observations attested by the original graph can support a new lead."""
        checks = {check.url: check for t in baseline.targets for check in t.checks}
        self.frozen = set(checks)
        for url, check in checks.items():
            record = self.read(url)
            if record.digest != check.digest or record.retrieved_at != check.retrieved_at:
                raise ValueError("Frozen metadata differs from baseline")
            if record.status in REDIRECTS:
                if check not in (
                    record.check("inconclusive", f"Redirect to {record.location}"),
                    record.check("failed", "Invalid, repeated or excessive redirect"),
                ):
                    raise ValueError("Frozen redirect differs from baseline")
            elif record.error or record.status != 200:
                if not record.error or check != record.check("failed", record.error):
                    raise ValueError("Frozen lookup failure differs from baseline")

    def read(self, url: str) -> _Response:
        path = self.folder / (hashlib.sha256(url.encode()).hexdigest() + ".json.gz")
        if path.exists():
            result = _Response.model_validate_json(gzip.decompress(path.read_bytes()))
            complete = result.status == 200 and not result.error
            digest = hashlib.sha256(result.body).hexdigest() if complete else None
            if (result.url != url or result.digest != digest or (not complete and result.body)
                    or (result.location and result.status not in REDIRECTS)):
                raise ValueError("Frozen metadata URL or digest mismatch")
            return result
        if self.replay:
            raise ValueError("Missing frozen metadata for replay")
        host = urlsplit(url).hostname
        for _ in range(2):
            wait = self.next_visit.get(host, 0) - time.monotonic()
            if wait > 30:
                result = _Response(url=url, retrieved_at=datetime.now(UTC), error="Retry-After exceeds limit")
                break
            if wait > 0:
                time.sleep(wait)
            self.next_visit[host] = time.monotonic() + (3.2 if host == DIRECTORY else 0.25)
            result, delay = _request(url)
            if not (result.status == 429 or (result.status or 0) >= 500
                    or result.status is None and result.error != "Non-public destination"):
                break
            self.next_visit[host] = max(self.next_visit[host], time.monotonic() + max(1, delay))
            if delay > 30:
                break
        tmp = path.with_suffix(".tmp")
        tmp.write_bytes(gzip.compress(result.model_dump_json().encode(), compresslevel=1))
        tmp.replace(path)
        return result

    def get(self, url: str, checks: list[PublisherCheck]) -> _Response | None:
        visited = set()
        while url:
            if self.frozen is not None and url not in self.frozen:
                return None
            visited.add(url)
            result = self.read(url)
            if result.status in REDIRECTS:
                url = _url(result.location)
                if not url or url in visited or len(visited) > 3:
                    checks.append(result.check("failed", "Invalid, repeated or excessive redirect"))
                    return None
                checks.append(result.check("inconclusive", f"Redirect to {url}"))
            elif result.error:
                checks.append(result.check("failed", result.error))
                return None
            else:
                return result
        return None


def _text(value: object) -> str:
    return value.strip() if isinstance(value, str) else ""


def _norm(value: str) -> str:
    return " ".join(re.findall(r"\w+", unicodedata.normalize("NFKC", value).casefold()))


def _apple_id(url: str) -> str:
    parts = urlsplit(url)
    if parts.hostname in {"podcasts.apple.com", DIRECTORY}:
        if match := re.search(r"/id(\d{1,16})/?$", parts.path):
            return match[1]
    return ""


def _directory(web: _Web, checks: list[PublisherCheck], name: str, apple: str) -> list[tuple[str, str]]:
    if apple:
        query = "lookup?" + urlencode(dict(id=apple, entity="podcast", country="US"))
    elif _norm(name) and len(name) <= 160:
        query = "search?" + urlencode(dict(term=name.casefold(), media="podcast", entity="podcast",
                                           country="US", limit=5))
    else:
        return []
    source = web.get(f"https://{DIRECTORY}/{query}", checks)
    if not source:
        return []
    try:
        rows = json.loads(source.body)["results"]
        if not isinstance(rows, list):
            raise ValueError()
    except (ValueError, TypeError, KeyError, RecursionError):
        checks.append(source.check("failed", "Invalid directory response"))
        return []
    feeds = []
    hits = []
    for row in rows[:5]:
        if not isinstance(row, dict):
            continue
        identifier = str(row.get("collectionId", ""))
        title = _text(row.get("collectionName") or row.get("trackName"))
        if not re.fullmatch(r"[1-9]\d{0,15}", identifier) or not title:
            continue
        if (apple and identifier != apple) or (not apple and _norm(title) != _norm(name)):
            continue
        feed = _url(_text(row.get("feedUrl")))
        feeds.append((identifier, feed))
        hits.append(identifier if feed else identifier + " (no HTTPS feed)")
    reason = "Directory candidates " + ", ".join(hits) if hits else "No matching directory entry"
    checks.append(source.check("inconclusive", reason))
    return feeds


@dataclass
class _Page:
    canonical: str = ""
    alternate: str = ""
    apple: str = ""
    show: str = ""
    show_url: str = ""
    episode: str = ""


def _page(response: _Response) -> _Page:
    html = BeautifulSoup(response.body.decode("utf-8", "replace"), "html.parser")
    page = _Page(canonical=response.url)
    for tag in html.find_all("link", href=True):
        href = _url(_text(tag.get("href")), response.url)
        if "canonical" in tag.get("rel", []) and urlsplit(href).hostname == urlsplit(response.url).hostname:
            page.canonical = href
        if "alternate" in tag.get("rel", []) and tag.get("type") == "application/rss+xml":
            page.alternate = page.alternate or href
    ids = {_apple_id(_url(_text(a.get("href")))) for a in html.find_all("a", href=True)}
    ids.discard("")
    if len(ids) == 1:
        page.apple = ids.pop()
    for script in html.find_all("script", type="application/ld+json", limit=10):
        try:
            data = json.loads(script.string or "")
        except (ValueError, RecursionError):
            continue
        if isinstance(data, dict):
            data = data.get("@graph", [data])
        if not isinstance(data, list):
            continue
        for entry in data:
            if not isinstance(entry, dict):
                continue
            name = _text(entry.get("name"))
            if entry.get("@type") == "PodcastSeries":
                page.show = name
                page.show_url = _url(_text(entry.get("url")), response.url) or page.canonical
            if entry.get("@type") == "PodcastEpisode":
                page.episode = name
                series = entry.get("partOfSeries")
                if isinstance(series, dict) and series.get("@type") == "PodcastSeries":
                    page.show = _text(series.get("name"))
                    page.show_url = _url(_text(series.get("url")), response.url)
    if not page.episode and html.find("audio") and page.apple:
        if title := html.find("meta", property="og:title"):
            page.episode = _text(title.get("content"))
    return page


@dataclass
class _Listing:
    name: str
    check: PublisherCheck
    apple: str = ""
    guid: str = ""
    direct: bool = False
    publisher_page: bool = False
    # Only matching installments, keyed by GUID or canonical URL.
    episodes: dict[tuple[str, str], str] = field(default_factory=dict)
    linked: set[tuple[str, str]] = field(default_factory=set)


def _feed(response: _Response, episode: str, page: _Page) -> _Listing | None:
    root = ElementTree.fromstring(response.body, forbid_dtd=True)
    channel = root.find("channel")
    if channel is None or not (name := _text(channel.findtext("title"))):
        return None
    listing = _Listing(name, response.check("verified", f"Podcast RSS channel {name}"))
    listing.guid = _text(channel.findtext("{https://podcastindex.org/namespace/1.0}guid"))
    if listing.guid:
        listing.check.reason += f". Publisher ID {listing.guid}"
    site = urlsplit(page.canonical).hostname
    listing.publisher_page = bool(site and site == urlsplit(_url(_text(channel.findtext("link")))).hostname)
    audio = False
    for item in channel.iterfind("item"):
        enclosure = item.find("enclosure")
        if enclosure is None or not enclosure.get("url") or not (
            enclosure.get("type", "").startswith("audio/")
            or AUDIO.search(enclosure.get("url").split("?")[0])
        ):
            continue
        audio = True
        if not episode:
            break
        url = _url(_text(item.findtext("link")))
        if site and site == urlsplit(url).hostname:
            listing.publisher_page = True
        title = _text(item.findtext("title"))
        linked = bool(url and url == page.canonical)
        if not title or not (linked or (_norm(episode) and _norm(title) == _norm(episode))):
            continue
        guid = _text(item.findtext("guid"))
        if guid or url:
            key = ("guid", guid) if guid else ("url", url)
            listing.episodes[key] = title
            if linked:
                listing.linked.add(key)
    return listing if audio else None


@dataclass
class _Evidence:
    checks: list[PublisherCheck] = field(default_factory=list)
    listings: list[_Listing] = field(default_factory=list)
    page: _Page = field(default_factory=_Page)
    page_check: PublisherCheck | None = None
    competing: bool = False


def _lookup(web: _Web, mention: Mention, hypothesis: Hypothesis, link: str) -> _Evidence:
    """Follow a supplied link and at most one advertised RSS alternate, then check directory hits."""
    result = _Evidence(page=_Page(canonical=link))
    checks = result.checks
    episode = hypothesis.name if mention.kind == "episode" else ""
    name = hypothesis.name if mention.kind == "show" else hypothesis.show_hint or ""
    linked_apple = _apple_id(link)
    direct = web.get(link, checks) if link and not linked_apple else None
    page = result.page
    header = direct.body[:4096] if direct else b""
    if (re.search(rb"<(?:html|head|!doctype html)\b", header, re.I)
            and not re.search(rb"<rss\b", header, re.I)):
        try:
            page = result.page = _page(direct)
            result.page_check = direct.check("inconclusive", "Publisher page requires podcast attribution")
        except (ValueError, RecursionError, AssertionError):
            checks.append(direct.check("failed", "Could not parse publisher page"))
        direct = None
    apple = linked_apple or page.apple

    def inspect(source: _Response, identifier: str = "", *, expected: str | None = None) -> None:
        try:
            listing = _feed(source, episode, page)
        except (ParseError, DefusedXmlException, LookupError, ValueError):
            checks.append(source.check("failed", "Invalid or unsafe metadata XML"))
            return
        if not listing:
            checks.append(source.check("inconclusive", "No podcast RSS with audio metadata"))
            return
        # An advertised feed or Apple link may be a cross-promotion.
        if expected is not None and _norm(listing.name) != _norm(expected):
            checks.append(source.check("inconclusive", f"Conflicting RSS title {listing.name}"))
            return
        listing.apple = identifier
        reciprocal = apple and (listing.publisher_page or page.show)
        listing.direct = not identifier or bool(linked_apple or reciprocal)
        result.listings.append(listing)

    if direct:
        inspect(direct)
    elif page.alternate:
        alternate = web.get(page.alternate, checks)
        if alternate:
            inspect(alternate, expected=page.show or None)
    if result.listings:
        name = result.listings[0].name
    elif page.show:
        name = page.show
    entries = _directory(web, checks, name, apple)
    result.competing = len({identifier for identifier, _ in entries}) > 1
    for identifier, url in entries:
        source = web.get(url, checks)
        if source:
            inspect(source, identifier, expected=None if linked_apple else name)
    if result.page_check:
        if not result.listings and page.show and page.show_url:
            if urlsplit(page.show_url).hostname == urlsplit(page.canonical).hostname:
                check = result.page_check.model_copy(update={
                    "outcome": "verified", "reason": "Publisher PodcastSeries metadata",
                })
                result.listings.append(_Listing(page.show, check, direct=True))
        checks.append(result.page_check)
    return result


@dataclass
class _Publishers:
    ids: dict[str, set[str]]  # final observation URL to possible stable show IDs
    conflicts: dict[str, list[PublisherCheck]]  # show IDs with competing publisher GUIDs


def _reconcile(observations: list[_Evidence]) -> _Publishers:
    """Only publisher-backed listings can associate a feed with a directory ID."""
    ids = defaultdict(set)
    publishers = defaultdict(dict)
    for found in observations:
        for row in found.listings:
            if row.apple:
                show_id = stable_id("show", "apple", row.apple)
                ids[row.check.url].add(show_id)
                if row.guid:
                    publishers[show_id][row.check.url] = row
    conflicts = {
        show_id: [row.check for row in rows.values()]
        for show_id, rows in publishers.items() if len({r.guid for r in rows.values()}) > 1
    }
    for found in observations:
        for row in found.listings:
            url = row.check.url
            if url in ids:
                continue
            if row.guid:
                ids[url].add(stable_id("show", "podcast:guid", row.guid))
            elif found.page_check and url == found.page_check.url:
                ids[url].add(stable_id("show", "page", found.page.show_url))
            else:
                ids[url].add(stable_id("show", "feed", url))
    return _Publishers(ids, conflicts)


def _merge_checks(target: Target, checks: list[PublisherCheck]) -> None:
    # One deterministic edge per source observation, even across repeated mentions and aliases.
    merged = {c.url: c for c in target.checks}
    for check in checks:
        old = merged.get(check.url)
        if old is None or (check.outcome == "verified", check.reason) > (old.outcome == "verified", old.reason):
            merged[check.url] = check
    target.checks = [merged[url] for url in sorted(merged)]


def _identify(evidence: _Evidence, publishers: _Publishers, targets: dict[str, Target],
              key: str, index: int, mention: Mention) -> tuple[Target, bool, bool]:
    """Build local targets from this hypothesis alone, retaining any competing observations."""
    hypothesis = mention.hypotheses[index]
    page = evidence.page
    checks = evidence.checks.copy()
    matches = defaultdict(list)
    for listing in evidence.listings:
        for show_id in publishers.ids[listing.check.url]:
            matches[show_id].append(listing)
    linked = {k for k, rows in matches.items() if any(r.direct or r.linked for r in rows)}
    choices = linked or matches.keys()
    conflict = len(choices) > 1 or (evidence.competing and not linked)
    for show_id in choices:
        if show_id in publishers.conflicts:
            conflict = True
            checks.extend(c.model_copy(update={
                "outcome": "inconclusive", "reason": f"{c.reason}. Competing publisher matches",
            }) for c in publishers.conflicts[show_id])
    if len(choices) == 1 and not conflict:
        show_id = next(iter(choices))
        rows = matches[show_id]
        show = Target(id=show_id, kind="show", name=min(r.name for r in rows))
        targets[show_id] = show
        for other in evidence.listings:
            if other not in rows:
                checks.append(other.check.model_copy(update={
                    "outcome": "inconclusive", "reason": "Different publisher than the supplied link",
                }))
        _merge_checks(show, checks + [r.check for r in rows])
        if mention.kind != "episode":
            return show, False, bool(linked)

        episodes = {k: v for row in rows for k, v in row.episodes.items()}
        urls = {k for row in rows for k in row.linked}
        if urls:
            episodes = {k: episodes[k] for k in urls}
        sources = [r.check for r in rows if r.episodes and (not urls or r.linked)]
        typed = page.show and _norm(page.show) == _norm(show.name)
        reciprocal = page.apple and any(r.apple == page.apple and r.publisher_page for r in rows)
        if not urls and page.episode and evidence.page_check and (typed or reciprocal):
            # A title shared with a different URL in the feed does not establish a GUID.
            page_key = ("url", page.canonical)
            episodes = {page_key: page.episode}
            sources = [evidence.page_check.model_copy(update={
                "outcome": "verified", "reason": "Publisher episode page with explicit show attribution",
            })]
            urls.add(page_key)
        if len(episodes) == 1:
            (scheme, value), title = next(iter(episodes.items()))
            episode_id = stable_id("episode", show_id, scheme, value)
            episode = Target(id=episode_id, kind="episode", name=title, show_id=show_id)
            targets[episode_id] = episode
            _merge_checks(episode, checks + [
                c.model_copy(update={"reason": f"{c.reason}. Episode {scheme} {value}"}) for c in sources
            ])
            return episode, False, bool(urls)
        conflict = bool(episodes)
    if conflict:
        reason = "Competing publisher matches"
    else:
        reason = "No matching installment in available archive"
    for row in evidence.listings:
        checks.append(row.check.model_copy(update={
            "outcome": "inconclusive", "reason": f"{row.check.reason}. {reason}",
        }))
    target = Target(id=stable_id("provisional", key, index),
                    kind="episode" if mention.kind == "episode" else "show", name=hypothesis.name)
    _merge_checks(target, checks)
    targets[target.id] = target
    return target, conflict, False


def _supported_name(mention: Mention, target: Target, context: list[str]) -> bool:
    """Literal title or an initialism expanded in an attributed ancestor."""
    name, quote = _norm(target.name), _norm(mention.quote)
    if not name or not quote:
        return False
    if name == quote:
        return True
    initials = "".join(word[0] for word in name.split())
    return len(initials) >= 2 and quote == initials and any(
        f" {name} " in f" {_norm(text)} " for text in context
    )


def correction_digest(corrections: list[Correction]) -> str:
    rows = [c.model_dump() for c in sorted(corrections, key=lambda c: c.mention_id)]
    return hashlib.sha256(json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


class _Saved(Record):
    revision: str
    corrections: list[Correction]


def resolve(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
            corrections: list[Correction] | Revision | None = None, replay: bool = False,
            baseline: Resolution | None = None) -> Resolution:
    """Bind choices to the ordered extraction. A sealed run always uses frozen inputs."""
    manifest = run_dir / "manifest.json"
    sealed = manifest.is_file()
    replay = replay or sealed
    folder = run_dir / "resolve"
    path = folder / "revision.json"
    key = stable_id("revision", capture.digest, capture.normalization,
                    TypeAdapter(list[Extraction]).dump_json(extractions).decode())
    saved = Review()
    if path.exists():
        data = _Saved.model_validate_json(path.read_bytes())
        if data.revision != key:
            raise ValueError("Stale resolver revision, use a new run for a new extraction")
        saved = Review(corrections=data.corrections)
        if corrections is not None:
            # Even an explicit replacement must not hide a corrupt saved choice.
            saved.validate_choices(validate_extractions(capture, extractions))
    elif replay:
        raise ValueError("Missing resolver revision for replay")

    if sealed:
        metadata = json.loads(manifest.read_bytes())
        if not isinstance(metadata, dict) or metadata.get("correction_digest") != correction_digest(saved.corrections):
            raise ValueError("Saved choices differ from the run manifest")
        if isinstance(corrections, list):
            raise ValueError("Use pipeline replay with corrections for a sealed run")

    web = _Web(folder, replay)
    if isinstance(corrections, Revision):
        if not replay or baseline is None:
            raise ValueError("Review requires frozen baseline")
        if (corrections.capture_digest != capture.digest or corrections.normalization != capture.normalization
                or sorted(saved.corrections, key=lambda c: c.mention_id)
                != sorted(baseline.corrections, key=lambda c: c.mention_id)):
            raise ValueError("Stale review or changed baseline corrections")
        review = corrections
        web.bind(baseline)
    else:
        review = saved if corrections is None else Review(corrections=corrections)
    if not replay:
        folder.mkdir(parents=True, exist_ok=True)
    result = _match(capture, extractions, web, review)
    if not replay:
        tmp = path.with_suffix(".tmp")
        tmp.write_text(_Saved(revision=key, corrections=review.corrections).model_dump_json())
        tmp.replace(path)
    return result


def resolve_frozen(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
                   corrections: list[Correction] | None = None) -> Resolution:
    """Match original or reviewed spans without reading or changing the saved review choices."""
    return _match(capture, extractions, _Web(run_dir / "resolve", replay=True),
                  Review(corrections=corrections or []))


def _match(capture: Capture, extractions: list[Extraction], web: _Web, review: Review) -> Resolution:
    extractions = review.effective(extractions)
    mentions = validate_extractions(capture, extractions)
    review.validate_choices(mentions)
    additions = {capture.mention_id(a.hn_id, a.mention) for a in review.additions}
    items = {i.hn_id: i for i in capture.items}
    changes = {c.mention_id: c for c in review.corrections}
    evidence = {}
    for result in extractions:
        for mention in result.mentions:
            key = capture.mention_id(result.hn_id, mention)
            links = items[result.hn_id].links
            overlap = {_url(l.url) for l in links if l.start < mention.end and l.end > mention.start}
            supplied = {_url(l.url) for l in links}
            for hn_id in mention.context_ids:
                supplied.update(_url(l.url) for l in items[hn_id].links)
            for i, hypothesis in enumerate(mention.hypotheses):
                link = _url(hypothesis.url or "")
                if key in additions and hypothesis.url and (not link or link not in supplied):
                    raise ValueError("Added URL absent from post and attributed context")
                if len(overlap) == 1:
                    link = next(iter(overlap))
                elif link not in supplied:
                    link = ""
                found = _lookup(web, mention, hypothesis, link)
                evidence[key, i] = found, bool(link and link in overlap)

    publishers = _reconcile([found for found, _ in evidence.values()])
    targets = {}
    candidates = []
    for key, mention in mentions.items():
        change = changes.get(key)
        scores = sorted((h.confidence for h in mention.hypotheses), reverse=True)
        context = [items[hn_id].text for hn_id in mention.context_ids]
        for i, hypothesis in enumerate(mention.hypotheses):
            found, anchored = evidence[key, i]
            local = {}
            target, conflict, linked = _identify(found, publishers, local, key, i, mention)
            verified = any(c.outcome == "verified" for c in target.checks)
            selected = change and change.hypothesis_index == i
            supported = (linked and anchored) or _supported_name(mention, target, context)
            headline = broader = False
            if change and not selected:
                status = "rejected"
            elif not verified:
                status = "ambiguous" if conflict else "provisional"
            elif mention.kind == "series":
                status = "ambiguous"
            else:
                headline = bool(selected or (len(scores) == 1 and scores[0] >= 0.90 and supported))
                broader = headline or (hypothesis.confidence == scores[0] and scores[0] >= 0.65
                                       and (len(scores) == 1 or scores[0] >= scores[1] + 0.15))
                status = "resolved" if headline else "ambiguous"
            note = None
            if key in additions and not verified:
                note = ("Competing publisher matches" if conflict
                        else "No matching publisher support in frozen observations")
            candidates.append(Candidate(mention_id=key, hypothesis_index=i, target_id=target.id,
                                        status=status, headline=headline, broader=broader,
                                        support_note=note))

            # A target's combined evidence and display name must never decide a later mention.
            for record in local.values():
                if record.id not in targets:
                    targets[record.id] = record
                else:
                    shared = targets[record.id]
                    shared.name = min(shared.name, record.name)
                    _merge_checks(shared, record.checks)

    resolution = Resolution(targets=[targets[k] for k in sorted(targets)], candidates=candidates,
                            corrections=review.corrections, additions=review.additions)
    resolution.validate_against(mentions)
    return resolution
