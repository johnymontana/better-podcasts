"""Review and public facts shared by targeted extraction and the paired build."""
import csv
from datetime import date
import io
import json
import re
from urllib.parse import urlsplit

from .catalog import EDITORIAL_HOLDS, public_url, publication_date, require, validate_listing

FIELDS = ("sourceSHA256 post start end candidate show method parent status reason "
          "publisher label certainty explanation listing episodeID").split()


def display_text(value):
    return (value.strip() and len(value) <= 240 and value.isprintable()
            and not re.search(r"(?i)https?://|[<>]", value))


def publisher_url(value, show):
    # Apple's episode identifier is specific to the page. Never admit it in enclosures.
    url = urlsplit(value)
    if url.hostname == "podcasts.apple.com":
        page = re.fullmatch(r"https://podcasts\.apple\.com/us/podcast/id([0-9]+)\?i=[1-9][0-9]*", value)
        return page is not None and page[1] == show["id"]
    return (public_url(value) and bool(url.path.strip("/")) and value != show["feed"]
            and not url.path.lower().endswith((".mp3", ".m4a", ".mp4", ".aac", ".wav", ".flac")))


def read_review(ledger, source_hash, shows):
    reader = csv.DictReader(io.StringIO(ledger.decode(), newline=""), strict=True)
    require(reader.fieldnames == FIELDS, "Invalid episode review columns")
    keys, rows, statuses = set(), [], {}
    targets, identities, decisions = {}, {}, {}
    for row in reader:
        require(None not in row and None not in row.values(), "Invalid episode review row")
        require(row["sourceSHA256"] == source_hash, "Episode review sourceSHA256 mismatch")
        for name in ("post", "start", "end"):
            row[name] = int(row[name])
        post, start, end = row["post"], row["start"], row["end"]
        key = post, start, end, row["candidate"]
        require(post > 0 and 0 <= start < end and row["candidate"].strip() and key not in keys,
                f"Invalid or duplicate episode span at {post}")
        keys.add(key)
        show, method, status = row["show"], row["method"], row["status"]
        require((not show or show in shows) and method in ("url", "name", "number", "guest", "topic", "reply")
                and status in ("candidate", "quarantine", "approved") and row["reason"].strip(),
                f"Invalid episode decision at {post}")
        if row["parent"]:
            row["parent"] = int(row["parent"])
            require(row["parent"] > 0, f"Invalid parent at {post}")
        elif method == "reply":
            raise ValueError(f"Missing parent at {post}")
        rows.append(row)
        publisher, episode = row["publisher"], row["episodeID"]
        for identity in (publisher, episode):
            if show and identity:
                require(statuses.setdefault((post, show, identity), status) == status,
                        f"Conflicting approval status at {post}")
        if status != "approved":
            continue

        require(show in shows and publisher_url(publisher, shows[show]),
                f"Missing or unsafe episode publisher at {post}")
        require(display_text(row["label"]) and row["certainty"] in ("confirmed", "possible")
                and (display_text(row["explanation"]) if row["certainty"] == "possible"
                     else not row["explanation"]), f"Invalid display evidence at {post}")
        require(row["listing"] in ("listed", "unavailable")
                and (row["listing"] == "unavailable" or episode)
                and (not episode or re.fullmatch("[0-9a-f]{64}", episode)), f"Invalid listing at {post}")
        target = show, publisher
        details = row["listing"], episode, row["label"]
        require(targets.setdefault(target, details) == details, f"Conflicting target at {post}")
        if episode:
            require(identities.setdefault(episode, target) == target, f"Conflicting episode ID at {post}")
        decision = row["certainty"], row["explanation"], row["parent"]
        require(decisions.setdefault((post, target), decision) == decision, f"Conflicting decision at {post}")
    return rows


def read_facts(data, rows, shows):
    """One exact fact per approved target. Unavailable targets export no identity or route."""
    expected = {(r["show"], r["publisher"]): r for r in rows if r["status"] == "approved"}
    facts = {}
    for line in data.splitlines():
        fact = json.loads(line)
        show, day, digest = fact["showID"], fact["captured"], fact["sha256"]
        target = show, fact["publisher"]
        require(target in expected and target not in facts and fact["feed"] == shows[show]["feed"],
                "Mismatched or duplicate publisher evidence")
        require(date.fromisoformat(day).isoformat() == day and re.fullmatch("[0-9a-f]{64}", digest),
                "Invalid episode capture")
        row = expected[target]
        listing = {k: v for k, v in fact.items() if k not in ("showID", "feed", "captured", "sha256", "publisher")}
        if row["listing"] == "listed":
            validate_listing(listing)
            held, _ = EDITORIAL_HOLDS.get((show, day, digest), (set(), None))
            require(row["episodeID"] == listing["id"] and listing["id"] not in held,
                    "Mismatched or withheld episode")
            listing.update(showID=show, title=row["label"], summary="")
        else:
            require(set(listing) <= {"published"}, "Unavailable episode has a listing")
            publication_date(listing)
        facts[target] = listing, day
    require(facts.keys() == expected.keys(), "Missing publisher evidence")
    return facts
