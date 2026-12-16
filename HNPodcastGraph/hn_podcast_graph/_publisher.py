"""Serial public metadata requests and frozen publisher observations for one run."""

import gzip
import hashlib
import ipaddress
import re
import socket
import time
from collections.abc import Callable
from datetime import UTC, datetime
from email.utils import parsedate_to_datetime
from pathlib import Path
from typing import Self
from urllib.parse import urljoin, urlsplit

import httpx
from pydantic import AwareDatetime, ConfigDict

from .contracts import PublisherCheck, Record, Resolution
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


def _retry_after(header: str) -> float:
    if header.isdecimal() and len(header) <= 10:
        return int(header)
    try:
        return max(0, parsedate_to_datetime(header).timestamp() - time.time())
    except (TypeError, ValueError, OverflowError):
        return 0


def _request(url: str) -> tuple[Observation, float]:
    """Pin a public address for this one connection, retaining the TLS and HTTP host."""
    record = Observation(url=url, retrieved_at=datetime.now(UTC))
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
                record.location = metadata_url(response.headers.get("location", ""), url)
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


class Client:
    """One serial resolver per run. Persist the terminal observation of every URL."""

    def __init__(self, folder: Path, request: Callable[[str], tuple[Observation, float]] | None = None):
        self.folder = folder
        self.request = request
        self.next_visit: dict[str, float] = {}
        self.frozen: set[str] | None = None

    @classmethod
    def live(cls, folder: Path) -> Self:
        return cls(folder, _request)

    @classmethod
    def reviewed(cls, folder: Path, baseline: Resolution) -> Self:
        """Only observations attested by the original graph can support a new lead."""
        checks = {check.url: check for t in baseline.targets for check in t.checks}
        client = cls(folder)
        client.frozen = set(checks)
        for url, check in checks.items():
            record = client.read(url)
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
            if not (result.status == 429 or (result.status or 0) >= 500
                    or result.status is None and result.error != "Non-public destination"):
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
                    checks.append(result.check("failed", "Invalid, repeated or excessive redirect"))
                    return None
                checks.append(result.check("inconclusive", f"Redirect to {url}"))
            elif result.error:
                checks.append(result.check("failed", result.error))
                return None
            else:
                return result
        return None
