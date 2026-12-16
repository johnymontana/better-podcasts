"""Resolve frozen hypotheses against public podcast metadata. See Resolution.md."""

import hashlib
import json
import re
import unicodedata
from collections import defaultdict
from dataclasses import dataclass, field
from pathlib import Path
from typing import Literal
from urllib.parse import urlencode, urlsplit
from xml.etree.ElementTree import ParseError

from bs4 import BeautifulSoup
from defusedxml import ElementTree
from defusedxml.common import DefusedXmlException
from pydantic import TypeAdapter

from ._publisher import DIRECTORY, Client, Observation, metadata_url
from .contracts import (
    Candidate, CandidateOutcome, Capture, Correction, Extraction, Hypothesis, Mention, PublisherCheck,
    Record, Resolution, Review, Revision, Target, stable_id, validate_extractions,
)
from .persistence import save_checkpoint

AUDIO = re.compile(r"\.(mp3|m4[ab]|aac|ogg|opus|wav|flac)$", re.I)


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


def _directory(web: Client, checks: list[PublisherCheck], name: str, apple: str) -> list[tuple[str, str]]:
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
        feed = metadata_url(_text(row.get("feedUrl")))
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


def _page(response: Observation) -> _Page:
    html = BeautifulSoup(response.body.decode("utf-8", "replace"), "html.parser")
    page = _Page(canonical=response.url)
    for tag in html.find_all("link", href=True):
        href = metadata_url(_text(tag.get("href")), response.url)
        if "canonical" in tag.get("rel", []) and urlsplit(href).hostname == urlsplit(response.url).hostname:
            page.canonical = href
        if "alternate" in tag.get("rel", []) and tag.get("type") == "application/rss+xml":
            page.alternate = page.alternate or href
    ids = {_apple_id(metadata_url(_text(a.get("href")))) for a in html.find_all("a", href=True)}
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
                page.show_url = metadata_url(_text(entry.get("url")), response.url) or page.canonical
            if entry.get("@type") == "PodcastEpisode":
                page.episode = name
                series = entry.get("partOfSeries")
                if isinstance(series, dict) and series.get("@type") == "PodcastSeries":
                    page.show = _text(series.get("name"))
                    page.show_url = metadata_url(_text(series.get("url")), response.url)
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


def _feed(response: Observation, episode: str, page: _Page) -> _Listing | None:
    root = ElementTree.fromstring(response.body, forbid_dtd=True)
    channel = root.find("channel")
    if channel is None or not (name := _text(channel.findtext("title"))):
        return None
    listing = _Listing(name, response.check("verified", f"Podcast RSS channel {name}"))
    listing.guid = _text(channel.findtext("{https://podcastindex.org/namespace/1.0}guid"))
    if listing.guid:
        listing.check.reason += f". Publisher ID {listing.guid}"
    site = urlsplit(page.canonical).hostname
    listing.publisher_page = bool(site and site == urlsplit(metadata_url(_text(channel.findtext("link")))).hostname)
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
        url = metadata_url(_text(item.findtext("link")))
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


def _lookup(web: Client, mention: Mention, hypothesis: Hypothesis, link: str) -> _Evidence:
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

    def inspect(source: Observation, identifier: str = "", *, expected: str | None = None) -> None:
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


@dataclass
class _PublisherDecision:
    target: Target
    support: Literal["linked", "verified", "missing", "competing"]
    show: Target | None = None  # Keep the verified show even if the episode is missing.


def _unmatched(evidence: _Evidence, checks: list[PublisherCheck], target: Target,
               conflict: bool, show: Target | None = None) -> _PublisherDecision:
    if conflict:
        reason = "Competing publisher matches"
    else:
        reason = "No matching installment in available archive"
    for row in evidence.listings:
        checks.append(row.check.model_copy(update={
            "outcome": "inconclusive", "reason": f"{row.check.reason}. {reason}",
        }))
    _merge_checks(target, checks)
    return _PublisherDecision(target, "competing" if conflict else "missing", show)


def _episode(evidence: _Evidence, rows: list[_Listing], show: Target,
             checks: list[PublisherCheck], provisional: Target) -> _PublisherDecision:
    """Identify an installment only within the established show."""
    page = evidence.page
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
        episode_id = stable_id("episode", show.id, scheme, value)
        episode = Target(id=episode_id, kind="episode", name=title, show_id=show.id)
        _merge_checks(episode, checks + [
            c.model_copy(update={"reason": f"{c.reason}. Episode {scheme} {value}"}) for c in sources
        ])
        return _PublisherDecision(episode, "linked" if urls else "verified", show)
    return _unmatched(evidence, checks, provisional, bool(episodes), show)


def _identify(evidence: _Evidence, publishers: _Publishers,
              key: str, index: int, mention: Mention) -> _PublisherDecision:
    """Choose the unique show for this hypothesis before attempting episode attribution."""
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
    provisional = Target(id=stable_id("provisional", key, index), name=mention.hypotheses[index].name,
                         kind="episode" if mention.kind == "episode" else "show")
    if conflict or not choices:
        return _unmatched(evidence, checks, provisional, conflict)

    show_id = next(iter(choices))
    rows = matches[show_id]
    show = Target(id=show_id, kind="show", name=min(r.name for r in rows))
    for other in evidence.listings:
        if other not in rows:
            checks.append(other.check.model_copy(update={
                "outcome": "inconclusive", "reason": "Different publisher than the supplied link",
            }))
    _merge_checks(show, checks + [r.check for r in rows])
    if mention.kind == "episode":
        return _episode(evidence, rows, show, checks, provisional)
    return _PublisherDecision(show, "linked" if linked else "verified")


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


def _eligibility(decision: _PublisherDecision, mention: Mention, index: int, anchored: bool,
                 context: list[str], choice: Correction | None) -> CandidateOutcome:
    """Decide membership using only this hypothesis and its alternatives, before display merging."""
    if choice and choice.hypothesis_index != index:
        return CandidateOutcome.REJECTED
    if decision.support == "missing":
        return CandidateOutcome.PROVISIONAL
    if decision.support == "competing" or mention.kind == "series":
        return CandidateOutcome.AMBIGUOUS
    if choice:
        return CandidateOutcome.HEADLINE

    score = mention.hypotheses[index].confidence
    if len(mention.hypotheses) == 1 and score >= 0.90:
        if (anchored and decision.support == "linked") or _supported_name(mention, decision.target, context):
            return CandidateOutcome.HEADLINE
    if score >= 0.65 and all(score >= other.confidence + 0.15
                             for i, other in enumerate(mention.hypotheses) if i != index):
        return CandidateOutcome.BROADER_ONLY
    return CandidateOutcome.AMBIGUOUS


def correction_digest(corrections: list[Correction]) -> str:
    rows = [c.model_dump() for c in sorted(corrections, key=lambda c: c.mention_id)]
    return hashlib.sha256(json.dumps(rows, sort_keys=True, separators=(",", ":")).encode()).hexdigest()


class _Saved(Record):
    revision: str
    corrections: list[Correction]


def _binding(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
             required: bool) -> _Saved:
    """Check the ordered extraction and original choices even when a review overrides them."""
    path = run_dir / "resolve/revision.json"
    key = stable_id("revision", capture.digest, capture.normalization,
                    TypeAdapter(list[Extraction]).dump_json(extractions).decode())
    if not path.exists():
        if required:
            raise ValueError("Missing resolver revision for replay")
        return _Saved(revision=key, corrections=[])

    saved = _Saved.model_validate_json(path.read_bytes())
    if saved.revision != key:
        raise ValueError("Stale resolver revision, use a new run for a new extraction")
    if saved.corrections:
        Review(corrections=saved.corrections).validate_choices(validate_extractions(capture, extractions))
    manifest = run_dir / "manifest.json"
    if manifest.is_file():
        metadata = json.loads(manifest.read_bytes())
        if not isinstance(metadata, dict) or metadata.get("correction_digest") != correction_digest(saved.corrections):
            raise ValueError("Saved choices differ from the run manifest")
    return saved


def resolve_live(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
                 corrections: list[Correction] | None = None) -> Resolution:
    """Initialize or resume a writable run. Only this path can fetch and save observations."""
    if (run_dir / "manifest.json").is_file():
        raise ValueError("Cannot run live resolution on a sealed run")
    saved = _binding(capture, extractions, run_dir, required=False)
    if corrections is not None:
        saved.corrections = corrections
    folder = run_dir / "resolve"
    folder.mkdir(parents=True, exist_ok=True)
    result = _match(capture, extractions, Client.live(folder), Review(corrections=saved.corrections))
    save_checkpoint(folder / "revision.json", saved.model_dump_json().encode())
    return result


def resolve_original(capture: Capture, extractions: list[Extraction], run_dir: Path) -> Resolution:
    """Replay the original extraction with its bound choices and required observations."""
    saved = _binding(capture, extractions, run_dir, required=True)
    return resolve_frozen(capture, extractions, run_dir, corrections=saved.corrections)


def resolve_reviewed(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
                     review: Revision, baseline: Resolution) -> Resolution:
    """Use only observations attested by the baseline verified by the pipeline."""
    saved = _binding(capture, extractions, run_dir, required=True)
    if (review.capture_digest != capture.digest or review.normalization != capture.normalization
            or correction_digest(saved.corrections) != correction_digest(baseline.corrections)):
        raise ValueError("Stale review or changed baseline corrections")
    web = Client.reviewed(run_dir / "resolve", baseline)
    return _match(capture, extractions, web, review)


def resolve(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
            corrections: list[Correction] | Revision | None = None, replay: bool = False,
            baseline: Resolution | None = None) -> Resolution:
    """Compatibility entry point. A seal forces frozen resolution even if replay was omitted."""
    sealed = (run_dir / "manifest.json").is_file()
    if isinstance(corrections, Revision):
        if not (sealed or replay) or baseline is None:
            raise ValueError("Review requires frozen baseline")
        return resolve_reviewed(capture, extractions, run_dir, review=corrections, baseline=baseline)
    if not (sealed or replay):
        return resolve_live(capture, extractions, run_dir, corrections=corrections)
    if corrections is None:
        return resolve_original(capture, extractions, run_dir)
    if sealed:
        raise ValueError("Use pipeline replay with corrections for a sealed run")
    # Legacy pre-seal preview still requires a matching saved extraction.
    _binding(capture, extractions, run_dir, required=True)
    return resolve_frozen(capture, extractions, run_dir, corrections=corrections)


def resolve_frozen(capture: Capture, extractions: list[Extraction], run_dir: Path, *,
                   corrections: list[Correction] | None = None) -> Resolution:
    """Match original or reviewed spans without reading or changing the saved review choices."""
    return _match(capture, extractions, Client(run_dir / "resolve"),
                  Review(corrections=corrections or []))


def _match(capture: Capture, extractions: list[Extraction], web: Client, review: Review) -> Resolution:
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
            overlap = {metadata_url(l.url) for l in links if l.start < mention.end and l.end > mention.start}
            supplied = {metadata_url(l.url) for l in links}
            for hn_id in mention.context_ids:
                supplied.update(metadata_url(l.url) for l in items[hn_id].links)
            for i, hypothesis in enumerate(mention.hypotheses):
                link = metadata_url(hypothesis.url or "")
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
        context = [items[hn_id].text for hn_id in mention.context_ids]
        for i in range(len(mention.hypotheses)):
            found, anchored = evidence[key, i]
            decision = _identify(found, publishers, key, i, mention)
            outcome = _eligibility(decision, mention, i, anchored, context, change)
            status, headline, broader = outcome.value
            note = None
            if key in additions and decision.support in {"missing", "competing"}:
                note = ("Competing publisher matches" if decision.support == "competing"
                        else "No matching publisher support in frozen observations")
            candidates.append(Candidate(mention_id=key, hypothesis_index=i, target_id=decision.target.id,
                                        status=status, headline=headline, broader=broader,
                                        support_note=note))

            # A target's combined evidence and display name must never decide a later mention.
            for record in (decision.show, decision.target):
                if record is None:
                    continue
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
