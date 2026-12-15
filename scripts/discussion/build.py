"""Build an ID-only Ask HN tree and reviewed show and episode evidence from pinned inputs."""
import argparse
from collections import Counter, defaultdict
import csv
from datetime import date
from hashlib import sha256
from html import unescape
import io
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from starter.catalog import generate, require
from starter.episodes import read_facts, read_review

ROOT = 50876124
PARSER = 2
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


def episode_evidence(rows, facts, posts, texts, mentions):
    """Re-evaluate availability and parent context before selecting any listings."""
    parents = {(m["post"], m["show"]) for m in mentions}
    spans, sources, targets, listings = set(), {}, set(), {}
    for row in rows:
        post, start, end = row["post"], row["start"], row["end"]
        show, parent = row["show"], row["parent"]
        spans.add((post, start, end))
        require(post in posts, f"Unknown episode source {post}")
        if parent:
            require(parent == posts[post]["parent"], f"Incorrect episode parent at {post}")
        if post not in texts:
            continue
        span = texts[post][start:end]
        require(end <= len(texts[post]) and span.strip()
                and (row["method"] != "url" or span.startswith("https://")), f"Invalid episode span at {post}")
        if (row["status"] != "approved" or posts[post]["author"] is None
                or parent and (parent, show) not in parents):
            continue

        target = show, row["publisher"]
        listing, day = facts[target]
        targets.add(target)
        edge = {key: row[key] for key in ("post", "start", "end", "show", "publisher", "label",
                                         "certainty", "listing", "parent", "explanation") if row[key] != ""}
        if "published" in listing:
            edge["published"] = listing["published"]
        if row["listing"] == "listed":
            edge["episodeID"] = listing["id"]
            listings[listing["id"]] = dict(listing, showID=show, title=row["label"], summary=""), day
        old = sources.get((post, target))
        if not old or (start, end) < (old["start"], old["end"]):
            sources[post, target] = edge

    order = {post: i for i, post in enumerate(posts)}
    edges = sorted(sources.values(), key=lambda m: (order[m["post"]], m["start"],
                                                   m.get("episodeID", m["publisher"]), m["end"]))
    counts = dict(episodeSpans=len(spans), releasedAssociations=len(edges), uniqueTargets=len(targets),
                  byCertainty=Counter(m["certainty"] for m in edges))
    return edges, listings, counts


def hypothetical_review(data):
    """Project a wholly reviewed batch in memory. Never change a source ledger."""
    reader = csv.DictReader(io.StringIO(data.decode(), newline=""), strict=True)
    output = io.StringIO(newline="")
    writer = csv.DictWriter(output, reader.fieldnames, lineterminator="\n")
    writer.writeheader()
    for row in reader:
        require(None not in row and None not in row.values(), "Invalid review row")
        if row["status"] == "candidate":
            row["status"] = "approved"
        writer.writerow(row)
    return output.getvalue().encode()


def build(source, catalog, review, revision, ledger=None, facts=None, frozen=None, *, preview=False):
    pins = dict(sourceSHA256=source, catalogSHA256=catalog, reviewSHA256=review)
    if ledger is not None:
        pins.update(episodeReviewSHA256=ledger, episodeFactsSHA256=facts, frozenSHA256=frozen)
    require(set(revision) == set(pins) | {"snapshotDate"}, "Incomplete or unexpected revision inputs")
    for field, data in pins.items():
        require(data is not None and revision[field] == sha256(data).hexdigest(), f"{field} mismatch")
    if preview:
        require(ledger is not None, "Preview requires a paired review")
        originals = {k: revision[k] for k in ("reviewSHA256", "episodeReviewSHA256")}
        review, ledger = hypothetical_review(review), hypothetical_review(ledger)
        revision = dict(revision, reviewSHA256=sha256(review).hexdigest(),
                        episodeReviewSHA256=sha256(ledger).hexdigest())
    date.fromisoformat(revision["snapshotDate"])
    shows = json.loads(catalog)
    by_id = {s["id"]: s for s in shows}
    if len(by_id) != len(shows):
        raise ValueError("Duplicate catalog ID")
    posts, texts, authors = parse(json.loads(source))
    mentions, exceptions, counts = review_mentions(review, by_id, posts, texts)
    seed = dict(story=ROOT, authorCount=authors, posts=list(posts.values()), mentions=mentions)
    inputs = dict(parserVersion=1, **revision)
    outputs, metrics = {}, {}
    if ledger is not None:
        rows = read_review(ledger, revision["sourceSHA256"], by_id)
        evidence = read_facts(facts, rows, by_id)
        edges, listings, metrics = episode_evidence(rows, evidence, posts, texts, mentions)
        hashes = {k: revision[k] for k in ("episodeReviewSHA256", "episodeFactsSHA256")}
        outputs = generate(frozen, catalog, reviewed=listings, hashes=hashes)
        starter = json.loads(outputs["StarterManifest.json"])
        metrics["addedListings"] = starter["addedListings"]
        inputs.update(parserVersion=PARSER, generatorVersion=starter["generatorVersion"],
                      starterSHA256=starter["outputSHA256"])
        seed.update(format=2, catalogSHA256=revision["catalogSHA256"],
                    starterSHA256=inputs["starterSHA256"], episodeMentions=edges)
    version = sha256(encode(inputs)).hexdigest()
    outputs["seed.json"] = encode(dict(seed, revision=version))
    outputs["exceptions.json"] = encode(exceptions, pretty=True)
    manifest = dict(inputs, revision=version, story=ROOT, commentPositions=len(posts) - 1,
                    distinctAuthors=authors, states=Counter(p["state"] for p in posts.values()),
                    catalogShows=len(shows), reviewSpans=counts, releasedMentions=len(mentions),
                    rawTextsReleased=0, outputs={k: sha256(v).hexdigest() for k, v in outputs.items()}, **metrics)
    if preview:
        manifest["preview"] = dict(originals, distribution="Hypothetical only. No distribution approval.")
    outputs["manifest.json"] = encode(manifest, pretty=True)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("revision", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--catalog", type=Path, default=CATALOG)
    parser.add_argument("--frozen", type=Path, default=CATALOG.parents[2] / "StarterCatalog/Frozen.jsonl")
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--preview", action="store_true",
                      help="hypothetical preview of all candidates in both ledgers, never for release")
    mode.add_argument("--release", metavar="APPROVED_MANIFEST_SHA256",
                      help="stage an exact reviewed pair using the separately approved manifest digest")
    args = parser.parse_args()
    ledger = args.revision / "episode-review.csv"
    episode_inputs = {}
    if ledger.exists():
        if args.output.exists() and any(args.output.iterdir()):
            parser.error("Choose an empty detached directory for paired output")
        episode_inputs = dict(ledger=ledger.read_bytes(),
                              facts=(args.revision / "episode-facts.jsonl").read_bytes(),
                              frozen=args.frozen.read_bytes())
    elif args.release is not None or args.preview:
        parser.error("This mode requires a paired review")
    outputs = build(args.archive.read_bytes(), args.catalog.read_bytes(),
                    (args.revision / "review.csv").read_bytes(),
                    json.loads((args.revision / "revision.json").read_bytes()), preview=args.preview, **episode_inputs)
    if episode_inputs:
        digest = sha256(outputs["manifest.json"]).hexdigest()
        if args.release is not None and digest != args.release:
            parser.error("Approved manifest digest mismatch")
        if args.preview:
            print("Hypothetical preview only. No distribution approval.")
        print(f"manifest.json SHA-256 {digest}")
    args.output.mkdir(parents=True, exist_ok=True)
    for name, data in outputs.items():
        (args.output / name).write_bytes(data)


if __name__ == "__main__":
    main()
