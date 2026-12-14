"""Build an ID-only Ask HN tree and approved show evidence from pinned inputs."""
import argparse
from collections import Counter, defaultdict
import csv
from datetime import date
from hashlib import sha256
from html import unescape
import io
import json
from pathlib import Path

ROOT = 50876124
PARSER = 1
CATALOG = Path(__file__).resolve().parents[2] / "BetterPodcasts/Resources/Catalog.json"


def encode(value, pretty=False):
    options = {"indent": 2} if pretty else {"separators": (",", ":")}
    return (json.dumps(value, sort_keys=True, ensure_ascii=False, **options) + "\n").encode()


def parse(tree):
    """Algolia nested items. A bare child ID preserves an unavailable position."""
    posts, texts, authors = {}, {}, {}

    def visit(node, parent, ordinal):
        if type(node) is int and parent is not None:
            node = {"id": node, "parent_id": parent, "type": "comment", "children": []}
        if not isinstance(node, dict):
            raise ValueError(f"Missing child ID at {parent}, position {ordinal}")
        item = node.get("id")
        if type(item) is not int or item <= 0 or item in posts:
            raise ValueError(f"Invalid, duplicate or cyclic item {item}")
        kind = "story" if parent is None else "comment"
        if (node.get("type") != kind or node.get("parent_id") != parent
                or node.get("story_id", ROOT) != ROOT or not isinstance(node.get("children"), list)):
            raise ValueError(f"Invalid parent, kind or children for {item}")
        text, author = node.get("text"), node.get("author")
        created = node.get("created_at_i")
        if (created is not None and type(created) is not int
                or text is not None and not isinstance(text, str)
                or author is not None and not isinstance(author, str)):
            raise ValueError(f"Invalid timestamp, author or text for {item}")
        state = "present" if text else "unavailable"
        if node.get("deleted") or node.get("dead") or text in ("[deleted]", "[dead]"):
            state = "deleted"
        author_id = None
        if state == "present":
            texts[item] = unescape(text)
            if author and author.strip() and author not in ("[deleted]", "[dead]"):
                author_id = authors.setdefault(author, len(authors) + 1)
        posts[item] = dict(id=item, parent=parent, ordinal=ordinal, state=state,
                           author=author_id, created=created)
        for index, child in enumerate(node["children"]):
            visit(child, item, index)

    if not isinstance(tree, dict) or tree.get("id") != ROOT:
        raise ValueError(f"Expected story {ROOT}")
    visit(tree, None, 0)
    return posts, texts, len(authors)


def review_mentions(review, catalog, posts, texts):
    groups = defaultdict(lambda: defaultdict(list))
    exceptions = []
    spans = set()
    counts = Counter()
    for row in csv.DictReader(io.StringIO(review.decode())):
        post, start, end = (int(row[k]) for k in ("post", "start", "end"))
        show, method, stance, status = (row[k] for k in ("show", "method", "stance", "status"))
        key = (post, start, end)
        if (key in spans or post not in posts or (show and show not in catalog)
                or stance not in ("positive", "neutral", "critical", "unclear")
                or status not in ("approved", "candidate", "quarantine")
                or method not in ("title", "alias", "reply", "url", "episode")
                or (not show or method == "episode") and status != "quarantine"
                or (method != "title" or status == "quarantine") and not row["reason"]):
            raise ValueError(f"Invalid review at {key}")
        spans.add(key)
        counts[status] += 1
        reason = None
        if post not in texts:
            reason = posts[post]["state"]
        else:
            text = texts[post]
            span = text[start:end]
            if (not 0 <= start < end <= len(text)
                    or method == "title" and (not show or span.casefold() != catalog[show]["title"].casefold())
                    or method == "url" and not span.startswith("https://")
                    or method == "reply" and posts[post]["parent"] is None):
                raise ValueError(f"Invalid span or method at {key}")
            if status == "quarantine":
                reason = row["reason"]
            elif posts[post]["author"] is None:
                reason = "absent-author"
        if reason:
            exceptions.append(dict(post=post, start=start, show=show or None, reason=reason))
        if show:
            groups[post][show].append((row, reason))

    # A reply alias requires a surviving parent match. Never copy the parent's stance.
    resolved, approved, mentions = set(), set(), []
    for post in posts:
        for show, rows in sorted(groups[post].items()):
            if any(reason for _, reason in rows):
                continue
            parent = posts[post]["parent"], show
            reply = any(r["method"] == "reply" for r, _ in rows)
            if reply and parent not in resolved:
                exceptions.append(dict(post=post, show=show, reason="unresolved-parent"))
                continue
            resolved.add((post, show))
            if any(r["status"] != "approved" for r, _ in rows) or reply and parent not in approved:
                continue
            approved.add((post, show))
            stances = {r["stance"] for r, _ in rows}
            first = rows[0][0]
            edge = dict(post=post, show=show, method=first["method"],
                        stance=first["stance"] if len(stances) == 1 else "unclear",
                        start=int(first["start"]), end=int(first["end"]))
            if first["context"]:
                edge["context"] = first["context"]
            mentions.append(edge)

    missing = [dict(show=show, post=s["commentID"]) for show, s in catalog.items()
               if (s["commentID"], show) not in resolved]
    return mentions, dict(catalogReview=missing, exclusions=exceptions), counts


def build(source, catalog, review, revision):
    for field, data in [("sourceSHA256", source), ("catalogSHA256", catalog), ("reviewSHA256", review)]:
        if revision[field] != sha256(data).hexdigest():
            raise ValueError(f"{field} mismatch")
    date.fromisoformat(revision["snapshotDate"])
    shows = json.loads(catalog)
    by_id = {s["id"]: s for s in shows}
    if len(by_id) != len(shows):
        raise ValueError("Duplicate catalog ID")
    posts, texts, authors = parse(json.loads(source))
    mentions, exceptions, counts = review_mentions(review, by_id, posts, texts)
    inputs = dict(parserVersion=PARSER, **revision)
    version = sha256(encode(inputs)).hexdigest()
    seed = dict(revision=version, story=ROOT, authorCount=authors,
                posts=list(posts.values()), mentions=mentions)
    outputs = {"seed.json": encode(seed), "exceptions.json": encode(exceptions, pretty=True)}
    manifest = dict(inputs, revision=version, story=ROOT, commentPositions=len(posts) - 1,
                    distinctAuthors=authors, states=Counter(p["state"] for p in posts.values()),
                    catalogShows=len(shows), reviewSpans=counts, releasedMentions=len(mentions),
                    rawTextsReleased=0, outputs={k: sha256(v).hexdigest() for k, v in outputs.items()})
    outputs["manifest.json"] = encode(manifest, pretty=True)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("revision", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    args = parser.parse_args()
    outputs = build(args.archive.read_bytes(), args.catalog.read_bytes(),
                    (args.revision / "review.csv").read_bytes(),
                    json.loads((args.revision / "revision.json").read_bytes()))
    args.output.mkdir(parents=True, exist_ok=True)
    for name, data in outputs.items():
        (args.output / name).write_bytes(data)


if __name__ == "__main__":
    main()
