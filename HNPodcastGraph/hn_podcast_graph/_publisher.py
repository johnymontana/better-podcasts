"""Serial public metadata requests and frozen publisher observations for one run."""

import gzip
import hashlib
import ipaddress
import re
import socket
import time
from collections import defaultdict
from collections.abc import Callable, Iterable
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from pathlib import Path
from typing import NamedTuple, Self
from urllib.parse import urljoin, urlsplit

import httpx
from pydantic import AwareDatetime, ConfigDict

from .contracts import PublisherCheck, Record
from .persistence import save_checkpoint

DIRECTORY = "itunes.apple.com"
MAX_BYTES = 8 * 1024 * 1024
MEDIA = re.compile(r"\.(mp3|mp4|m4[avb]|aac|ogg|opus|wav|flac|webm|mov|m3u8|pdf|zip)$", re.I)
REDIRECTS = {301, 302, 303, 307, 308}


def metadata_url(value: str, base: str = "") -> str:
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


class Observation(Record):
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

    def redirect(self, destination: str = "") -> PublisherCheck:
        if destination:
            return self.check("inconclusive", f"Redirect to {destination}")
        return self.check("failed", "Invalid, repeated or excessive redirect")

    def attest(self, check: PublisherCheck) -> None:
        if self.digest != check.digest or self.retrieved_at != check.retrieved_at:
            raise ValueError("Frozen metadata differs from baseline")
        if self.status in REDIRECTS:
            # A valid destination may still have exceeded a particular traversal's limits.
            if check not in (self.redirect(), self.redirect(metadata_url(self.location))):
                raise ValueError("Frozen redirect differs from baseline")
        elif self.error or self.status != 200:
            if not self.error or check != self.check("failed", self.error):
                raise ValueError("Frozen lookup failure differs from baseline")


class Attempt(NamedTuple):
    observation: Observation
    retry_delay: float | None = None


def _retry_after(header: str) -> float:
    if header.isdecimal() and len(header) <= 10:
        return int(header)
    try:
        return max(0, parsedate_to_datetime(header).timestamp() - time.time())
    except (TypeError, ValueError, OverflowError):
        return 0


def _request(url: str) -> Attempt:
    """Pin a public address for this one connection, retaining the TLS and HTTP host."""
    record = Observation(url=url, retrieved_at=datetime.now(UTC))
    try:
        original = httpx.URL(url)
        host = original.raw_host.decode("ascii")
        ips = [ipaddress.ip_address(row[4][0])
               for row in socket.getaddrinfo(host, 443, type=socket.SOCK_STREAM)]
        if not ips or any(not ip.is_global or ip.is_multicast for ip in ips):
            record.error = "Non-public destination"
            return Attempt(record)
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
                record.location = metadata_url(response.headers.get("location", ""), url)
                return Attempt(record)
            if record.status != 200:
                record.error = "Metadata unavailable"
                if record.status == 429 or record.status >= 500:
                    return Attempt(record, _retry_after(response.headers.get("retry-after", "")))
                return Attempt(record)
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
                        return Attempt(record)
                    data.extend(chunk)
                record.body = bytes(data)
                record.digest = hashlib.sha256(record.body).hexdigest()
    except (OSError, httpx.HTTPError, ValueError) as error:
        record.error = type(error).__name__
        return Attempt(record, 0 if record.status is None else None)
    return Attempt(record)


class Client:
    """One serial resolver per run. Persist the terminal observation of every URL."""

    def __init__(self, folder: Path, request: Callable[[str], Attempt] | None = None):
        self.folder = folder
        self.request = request
        self.next_visit: dict[str, float] = {}
        self.frozen: set[str] | None = None

    @classmethod
    def live(cls, folder: Path) -> Self:
        return cls(folder, _request)

    @classmethod
    def reviewed(cls, folder: Path, checks: Iterable[PublisherCheck]) -> Self:
        """Only observations attested by the original graph can support a new lead."""
        by_url = defaultdict(list)
        for check in checks:
            by_url[check.url].append(check)
        client = cls(folder)
        client.frozen = set(by_url)
        for url, attestations in by_url.items():
            record = client.read(url)
            for check in attestations:
                record.attest(check)
        return client

    def read(self, url: str) -> Observation:
        path = self.folder / (hashlib.sha256(url.encode()).hexdigest() + ".json.gz")
        if path.exists():
            result = Observation.model_validate_json(gzip.decompress(path.read_bytes()))
            complete = result.status == 200 and not result.error
            digest = hashlib.sha256(result.body).hexdigest() if complete else None
            if (result.url != url or result.digest != digest or (not complete and result.body)
                    or (result.location and result.status not in REDIRECTS)):
                raise ValueError("Frozen metadata URL or digest mismatch")
            return result
        if self.request is None:
            raise ValueError("Missing frozen metadata for replay")
        host = urlsplit(url).hostname
        for _ in range(2):
            wait = self.next_visit.get(host, 0) - time.monotonic()
            if wait > 30:
                result = Observation(url=url, retrieved_at=datetime.now(UTC), error="Retry-After exceeds limit")
                break
            if wait > 0:
                time.sleep(wait)
            self.next_visit[host] = time.monotonic() + (3.2 if host == DIRECTORY else 0.25)
            result, delay = self.request(url)
            if delay is None:
                break
            self.next_visit[host] = max(self.next_visit[host], time.monotonic() + max(1, delay))
            if delay > 30:
                break
        save_checkpoint(path, gzip.compress(result.model_dump_json().encode(), compresslevel=1))
        return result

    def get(self, url: str, checks: list[PublisherCheck]) -> Observation | None:
        visited = set()
        while url:
            if self.frozen is not None and url not in self.frozen:
                return None
            visited.add(url)
            result = self.read(url)
            if result.status in REDIRECTS:
                url = metadata_url(result.location)
                if not url or url in visited or len(visited) > 3:
                    checks.append(result.redirect())
                    return None
                checks.append(result.redirect(url))
            elif result.error:
                checks.append(result.check("failed", result.error))
                return None
            else:
                return result
        return None
