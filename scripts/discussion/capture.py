"""Fetch one new revision. Keep this private archive outside the repository."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
import json
from pathlib import Path
from urllib.request import urlopen

from build import ROOT, parse


def changes(previous, posts):
    if previous is None:
        return None
    if previous["story"] != ROOT:
        raise ValueError("Cannot compare different discussions")
    old = {p["id"]: p["state"] for p in previous["posts"]}
    new = {p["id"]: p["state"] for p in posts}
    delta = dict(added=sorted(new.keys() - old.keys()), removed=sorted(old.keys() - new.keys()))
    for state in ("deleted", "unavailable"):
        delta[state] = sorted(k for k, v in new.items() if v == state and old.get(k) != state)
    return delta


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--previous", type=Path, help="previous redacted seed.json")
    args = parser.parse_args()
    if Path(__file__).resolve().parents[2] in args.archive.resolve().parents:
        parser.error("Choose a private location outside the repository")
    previous = json.loads(args.previous.read_bytes()) if args.previous else None
    with urlopen(f"https://hn.algolia.com/api/v1/items/{ROOT}", timeout=60) as response:
        source = response.read()
    posts, _, authors = parse(json.loads(source))
    report = dict(snapshotDate=datetime.now(timezone.utc).date().isoformat(),
                  sourceSHA256=sha256(source).hexdigest(), distinctAuthors=authors,
                  commentPositions=len(posts) - 1, changes=changes(previous, posts.values()))
    with args.archive.open("xb") as file:
        file.write(source)
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
