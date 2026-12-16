"""Capture an ordered, independently sourced Hacker News thread."""

import hashlib
import json
import re
import time
import warnings
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from html import unescape
from html.parser import HTMLParser
from pathlib import Path

import httpx
from pydantic import (
    AwareDatetime, BaseModel, Field, NonNegativeInt, PositiveInt, ValidationError,
)

from .contracts import Capture, Digest, Item, Link, Record
from .persistence import save_checkpoint


ROOT = 50876124
SOURCE = "https://hacker-news.firebaseio.com/v0/item/{}.json"
NORMALIZATION = "hn-html-v1"
MAX_ITEMS = 10_000
MAX_BYTES = 1_048_576


class _HTML(HTMLParser):
    """Map [start, end) code points in visible text to source HTML runs.

    Source offsets count characters in the decoded HN title and text fields
    joined by two newlines. Each entity and inserted line break is one run.
    """

    def __init__(self, source: str):
        super().__init__(convert_charrefs=False)
        self.source = source
        self.lines = [0] + [m.end() for m in re.finditer("\n", source)]
        self.text = ""
        self.offsets = []
        self.links = []
        self.anchor = None
        self.feed(source)
        self.close()
        # Keep bare URLs too, without duplicating linked text or truncated labels.
        for match in re.finditer(r'https?://[^\s<>"]+', self.text):
            if not any(link.start <= match.start() < link.end for link in self.links):
                url = match.group().rstrip(".,!?;:")
                self.links.append(Link(start=match.start(), end=match.start() + len(url), url=url))
        self.links.sort(key=lambda link: link.start)

    def _pos(self):
        line, column = self.getpos()
        return self.lines[line - 1] + column

    def _emit(self, text: str, length: int):
        pos = self._pos()
        self.offsets.append([len(self.text), len(self.text) + len(text), pos, pos + length])
        self.text += text

    def handle_data(self, data):
        self._emit(data, len(data))

    def handle_entityref(self, name):
        entity = f"&{name}"
        if self.source.startswith(";", self._pos() + len(entity)):
            entity += ";"
        self._emit(unescape(entity), len(entity))

    def handle_charref(self, name):
        self.handle_entityref("#" + name)

    def handle_starttag(self, tag, attrs):
        if tag in {"p", "pre", "br", "li"} and self.text and not self.text.endswith("\n"):
            self._emit("\n", len(self.get_starttag_text()))
        if tag == "a":
            url = (dict(attrs).get("href") or "").strip()
            self.anchor = (len(self.text), url)

    def handle_endtag(self, tag):
        if tag == "a" and self.anchor:
            start, url = self.anchor
            if url and start < len(self.text):
                self.links.append(Link(start=start, end=len(self.text), url=url))
            self.anchor = None


class _HN(BaseModel, strict=True):
    """Only fields used here. Retain the original response separately."""

    id: PositiveInt
    type: str | None = None
    parent: PositiveInt | None = None
    time: NonNegativeInt | None = None
    by: str | None = None
    title: str | None = None
    text: str | None = None
    kids: list[PositiveInt] = Field(default_factory=list)
    descendants: NonNegativeInt | None = None
    deleted: bool = False
    dead: bool = False


class _Response(Record):
    requested_at: AwareDatetime
    retrieved_at: AwareDatetime
    digest: Digest
    body: str


class _FreshFailure(ValueError):
    """A failed fetch or payload that can be retried on resume."""


def _request(client: httpx.Client, hn_id: int) -> bytes:
    """Serial, bounded requests. Never follow links supplied in the thread."""
    for attempt in range(3):
        delay = 2 ** attempt
        try:
            with client.stream("GET", SOURCE.format(hn_id)) as response:
                status = response.status_code
                if status == 200:
                    body = bytearray()
                    deadline = time.monotonic() + 30
                    for chunk in response.iter_bytes():
                        if len(body) + len(chunk) > MAX_BYTES or time.monotonic() > deadline:
                            raise ValueError("response exceeded capture limits")
                        body.extend(chunk)
                    return bytes(body)
                reason = f"HTTP {status}"
                if status != 429 and status < 500:
                    break
                retry = response.headers.get("Retry-After")
                if retry:
                    try:
                        seconds = int(retry)
                    except ValueError:
                        try:
                            after = parsedate_to_datetime(retry)
                            seconds = (after - datetime.now(UTC)).total_seconds()
                        except (TypeError, ValueError, OverflowError):
                            seconds = 0
                    delay = max(delay, seconds)
        except httpx.RequestError as exc:
            reason = type(exc).__name__
        if attempt == 2 or delay > 60:
            break
        time.sleep(delay)
    raise ValueError(reason)


def _payload(record: _Response, hn_id: int) -> _HN | None:
    try:
        data = None if record.body.strip() == "null" else _HN.model_validate_json(record.body)
    except ValidationError:
        raise ValueError("invalid HN JSON or item fields") from None
    if data is not None and data.id != hn_id:
        raise ValueError("wrong HN item ID")
    return data


def _observe(path: Path, hn_id: int, client: httpx.Client | None) -> tuple[_Response, _HN | None]:
    if path.exists():
        try:
            record = _Response.model_validate_json(path.read_bytes())
        except ValidationError:
            raise ValueError(f"invalid response checkpoint {path.name}") from None
        if hashlib.sha256(record.body.encode()).hexdigest() != record.digest:
            raise ValueError(f"response hash mismatch for {path.name}")
        return record, _payload(record, hn_id)
    if client is None:
        raise ValueError(f"missing frozen response {path.name}")

    start = datetime.now(UTC)
    try:
        body = _request(client, hn_id)
        record = _Response(requested_at=start, retrieved_at=datetime.now(UTC),
                           digest=hashlib.sha256(body).hexdigest(), body=body.decode())
        data = _payload(record, hn_id)
    except UnicodeDecodeError:
        raise _FreshFailure("invalid UTF-8 response") from None
    except ValueError as exc:
        raise _FreshFailure(str(exc)) from None
    save_checkpoint(path, record.model_dump_json().encode())
    return record, data


def _item(record: _Response, data: _HN | None, position: dict) -> tuple[Item, list]:
    fields = dict(position, digest=record.digest, retrieved_at=record.retrieved_at)
    if data is None:
        return Item(**fields, state="null"), []
    fields["time"] = data.time
    root = position["parent_id"] is None
    if data.type and data.type != ("story" if root else "comment"):
        return Item(**fields, state="failed", error="unexpected HN item type"), []
    if data.parent != position["parent_id"] and (
        data.parent is not None or not (data.deleted or data.dead)
    ):
        return Item(**fields, state="failed", error=f"wrong parent {data.parent}"), []
    if data.deleted or data.dead:
        return Item(**fields, state="deleted" if data.deleted else "dead"), []
    html = _HTML("\n\n".join(filter(None, (data.title, data.text))))
    if not html.text.strip():
        return Item(**fields, state="empty"), []
    author = data.by if data.by and data.by.strip() else None
    return Item(**fields, state="available", text=html.text, links=html.links,
                author=author), html.offsets


def _closing_story(
    directory: Path, client: httpx.Client | None, story: Item, errors: list[str],
) -> tuple[datetime, str | None, _HN | None]:
    if story.state != "available":
        errors.append("story unavailable")
    if errors:
        return datetime.now(UTC), None, None
    try:
        record, end = _observe(directory / "end.json", ROOT, client)
    except _FreshFailure as exc:
        errors.append(f"closing request: {exc}")
        return datetime.now(UTC), None, None

    closing, _ = _item(record, end, dict(hn_id=ROOT, parent_id=None, ordinal=0))
    if end is None or closing.state != "available":
        errors.append("closing story unavailable")
    elif len(end.kids) != len(set(end.kids)):
        errors.append("duplicate closing child ID")
    return record.retrieved_at, record.digest, end


def _compare_roots(
    root: _HN | None, end: _HN | None, observed: int, errors: list[str],
) -> list[str]:
    discrepancies = []
    start_count = root.descendants if root else None
    end_count = end.descendants if end else None
    for stage, count in (("start", start_count), ("end", end_count)):
        if count is not None and count != observed:
            discrepancies.append(f"{stage} advertised {count}, observed {observed} replies")
    if root and end:
        if start_count != end_count:
            discrepancies.append("advertised descendants changed")
        if root.kids != end.kids:
            discrepancies.append("ordered root children changed")
            if set(end.kids) - set(root.kids):
                errors.append("new root children at close, start a fresh capture")
    return discrepancies


def _crawl(directory: Path, client: httpx.Client | None) -> tuple[Capture, dict]:
    started = datetime.now(UTC)
    items, children, offsets = [], {}, {}
    errors = []
    root = None
    pending = [(ROOT, None, 0)]
    while pending:
        hn_id, parent, ordinal = pending.pop()
        if hn_id in children:
            errors.append(f"duplicate or cyclic ID {hn_id} under {parent} at {ordinal}")
            continue
        if len(items) >= MAX_ITEMS:
            errors.append("item limit reached")
            break
        position = dict(hn_id=hn_id, parent_id=parent, ordinal=ordinal)
        path = directory / "items" / f"{hn_id}.json"
        try:
            record, data = _observe(path, hn_id, client)
        except _FreshFailure as exc:
            item = Item(**position, state="failed", digest=None, retrieved_at=datetime.now(UTC),
                        error=str(exc))
            data, mapping = None, []
        else:
            item, mapping = _item(record, data, position)
            if parent is None:
                root, started = data, record.requested_at
        items.append(item)
        if item.error:
            errors.append(f"item {hn_id}: {item.error}")
        if mapping:
            offsets[str(hn_id)] = mapping
        kids = data.kids if data else []
        children[hn_id] = kids
        # Stack in reverse so traversal visits each sibling subtree in HN order.
        pending.extend((kid, hn_id, i) for i, kid in reversed(list(enumerate(kids))))

    ended, end_digest, end = _closing_story(directory, client, items[0], errors)
    observed = len(items) - 1
    discrepancies = _compare_roots(root, end, observed, errors)
    fields = dict(source=SOURCE.format(ROOT), root_id=ROOT, started_at=started, ended_at=ended,
                  normalization=NORMALIZATION, start_descendants=root.descendants if root else None,
                  end_descendants=end.descendants if end else None,
                  end_kids=end.kids if end else None, items=items)
    manifest = dict(fields, complete=not errors, errors=errors, discrepancies=discrepancies,
                    observed_descendants=observed, end_digest=end_digest,
                    kids={str(k): v for k, v in children.items()}, offsets=offsets)
    manifest["items"] = [i.model_dump(mode="json") for i in items]
    manifest.update(started_at=started.isoformat(), ended_at=ended.isoformat())
    data = json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode()
    manifest["digest"] = hashlib.sha256(data).hexdigest()
    return Capture(**fields, digest=manifest["digest"]), manifest


def capture(
    run_dir: Path, *, replay: bool = False, transport: httpx.BaseTransport | None = None,
) -> Capture:
    """Resume missing requests, or reconstruct a frozen traversal entirely offline."""
    directory = run_dir / "capture"
    path = directory / "manifest.json"
    previous = json.loads(path.read_bytes()) if path.exists() else None
    if previous is not None and previous["complete"]:
        result, manifest = _crawl(directory, None)
        if manifest != previous:
            raise ValueError("frozen capture manifest mismatch")
        return result
    if replay:
        raise ValueError("missing or incomplete frozen capture")

    (directory / "items").mkdir(parents=True, exist_ok=True)
    with httpx.Client(transport=transport, timeout=10) as client:
        result, manifest = _crawl(directory, client)
    save_checkpoint(path, json.dumps(manifest, indent=2).encode())
    if not manifest["complete"]:
        raise ValueError(f"incomplete capture, see {path}: {manifest['errors'][0]}")
    for discrepancy in manifest["discrepancies"]:
        warnings.warn(discrepancy, stacklevel=2)
    return result
