#!/usr/bin/env python3
"""Maintainer-only download of the public feeds. Never run from verification."""
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import re
import subprocess
from urllib.parse import urlsplit

catalog = Path("BetterPodcasts/Resources/Catalog.json").read_bytes()
shows = json.loads(catalog)
directory = Path(".build/starter/raw")
directory.mkdir(parents=True, exist_ok=True)


def capture(show):
    path = directory / (show["id"] + ".xml")
    result = subprocess.run([
        "curl", "-q", "--silent", "--fail", "--location", "--max-redirs", "5",
        "--proto", "=https", "--max-time", "30", "--max-filesize", "16777216",
        "--user-agent", "BetterPodcasts/1.0 (public feed metadata)",
        "--output", str(path), "--write-out", "%{http_code}", show["feed"],
    ], stdout=subprocess.PIPE, text=True)
    row = dict(showID=show["id"], feed=show["feed"],
               captured=datetime.now(timezone.utc).date().isoformat())
    if result.returncode:
        path.unlink(missing_ok=True)
        row["failure"] = f"HTTP {result.stdout}" if result.returncode == 22 else f"curl {result.returncode}"
    else:
        row["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
    return row


for show in shows:
    url = urlsplit(show["feed"])
    if (url.scheme != "https" or not url.hostname or url.username is not None or
            not re.fullmatch(r"[a-z0-9-]+", show["id"])):
        raise ValueError("Invalid show or feed")
if len({s["id"] for s in shows}) != 324 or len({s["feed"] for s in shows}) != 324 or len(shows) != 324:
    raise ValueError("Expected 324 distinct shows and feeds")

with ThreadPoolExecutor(max_workers=6) as pool:
    rows = list(pool.map(capture, shows))
index = dict(catalogSHA256=hashlib.sha256(catalog).hexdigest(), sources=rows)
(directory / "capture.json").write_text(json.dumps(index))
print(f"Captured {sum('sha256' in row for row in rows)} of {len(rows)} feeds")
