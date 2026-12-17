"""Shared validation, ordinary starter selection and approved additions."""
from datetime import date, datetime, timezone
from hashlib import sha256
import json
import re
from urllib.parse import parse_qsl, unquote, urlsplit

# December 15 approval covers the exact pending manifest in d1328a7.
REVIEWED_MANIFEST = "4b06fc5492dd902d64afc876116d83642e5a0170b8c96e5696d0e99757617daf"
# Preserve the parser's original facts. These decisions apply only to these
# dated XML captures and episode IDs. Review a new capture independently.
EDITORIAL_HOLDS = {
    ("1480270157", "2026-12-14", "c892a52b488a17c363f656c64d802b901755f97ee2a620a27d312b486b242421"): (
        {
            "3445f93ebb0eaef6710a538506d070b5afe9eb430faf82e7ee46c88f0a371aa5",
            "8356dfaa8a92026986ce0833069f291617eb654edab76ecd2aacf69fc329b6b8",
            "7a37000d11322454361035b6de22b1776a874e4e9829b5349db0d42a8fd939c1",
        },
        "All three listings belong to season two of the shared feed. Hunting Warhead is season one.",
    ),
    ("redbar", "2026-12-14", "9126a7b5a54553ac52f0795a81e61ca6356983d5eccc560b803ad8123ca0241f"): (
        {"4a5de7df43f403280338dbcf3ad995e605fa0425dc95db08ac46993201cab92d"},
        "The same 15-second audio clip appears on 28 distinct entries.",
    ),
}
# Only observed public routing parameters. Keep the entire URL or omit the
# entry. Stripping parameters could break playback and change URL-based IDs.
PUBLIC_KEYS = set("""aid awCollectionId awEpisodeId feed dest-id in_playlist utm_source
    modified sid source updated rssID refId nocache v ext ttag d e p size t""".split())


def require(condition, message):
    if not condition:
        raise ValueError(message)


def encode(value):
    return (json.dumps(value, sort_keys=True, separators=(",", ":"), allow_nan=False) + "\n").encode()


def public_url(value):
    url = urlsplit(value)
    return (value.isascii() and not re.search(r"[\s\x00-\x1f]", value)
            and value.startswith("https://") and bool(url.hostname) and url.username is None
            and "#" not in value and "\\" not in value and url.port in (None, 443) and len(value) <= 1024
            and not re.search(r"(?i)[a-z0-9]{44}|(?:token|sig|auth|password|key)(?:=|/)", unquote(url.path))
            and all(k in PUBLIC_KEYS and re.fullmatch(r"[\w.:-]{0,48}", v)
                    for k, v in parse_qsl(url.query, keep_blank_values=True)))


def validate_catalog(catalog):
    shows = json.loads(catalog)
    by_id = {s["id"]: s for s in shows}
    require(len(shows) == len(by_id) == len({s["feed"] for s in shows}), "Invalid catalog")
    for show in shows:
        url = urlsplit(show["feed"])
        require(re.fullmatch("[a-z0-9-]+", show["id"]) and url.scheme == "https" and url.hostname
                and url.username is None and show["commentID"] > 0, "Missing source or unsafe feed")
    return by_id


def publication_date(fact):
    if "published" in fact:
        require(type(fact["published"]) in (float, int), "Invalid publication date")
        return datetime.fromtimestamp(fact["published"], timezone.utc)


def validate_listing(fact):
    required = {"id", "audioURL", "duration"}
    require(required <= set(fact) <= required | {"published"}, "Invalid episode fields")
    require(re.fullmatch("[0-9a-f]{64}", fact["id"]), "Invalid episode ID")
    require(public_url(fact["audioURL"]), "Unsafe or unreviewed enclosure URL")
    require(type(fact["duration"]) in (float, int) and 0 <= fact["duration"] < 31536000,
            "Invalid duration")
    return publication_date(fact)


def generate(frozen, catalog, sample=False, *, reviewed=None, hashes=None):
    """Build exclusively from the frozen factual extract and the reviewed catalog."""
    shows = validate_catalog(catalog)
    ids, seen, episodes, inventory = set(), set(), [], []
    for line in frozen.splitlines():
        row = json.loads(line)
        facts = row.pop("facts")
        show_id = row["showID"]
        show = shows.get(show_id)
        require(show and show_id not in seen and row["feed"] == show["feed"], "Unknown or duplicate feed")
        seen.add(show_id)
        captured = date.fromisoformat(row["captured"])
        require(captured.isoformat() == row["captured"], "Invalid source date")
        require(set(row) <= {"showID", "feed", "captured", "sha256", "failure", "withheldURLs"},
                "Unexpected source metadata")
        if "withheldURLs" in row:
            require(type(row["withheldURLs"]) is int and row["withheldURLs"] > 0, "Invalid exclusion count")
        require(len(facts) <= 3 and (not facts or "failure" not in row), "Invalid listing count")
        require(re.fullmatch("[0-9a-f]{64}", row.get("sha256", "")) or
                (not facts and re.fullmatch(r"(HTTP|curl) \d+", row["failure"])), "Missing input hash")
        if len(facts) < 3:
            require(facts or row.get("failure") or row.get("withheldURLs"), "Missing exclusion reason")
            row["exception"] = row.pop("failure", "Too few eligible enclosures" if facts else "All URLs withheld")
        capture = (show_id, row["captured"], row.get("sha256"))
        held, reason = EDITORIAL_HOLDS.get(capture, (set(), None))
        for i, fact in enumerate(facts, start=1):
            stamp = validate_listing(fact)
            key = fact["id"]
            require(key not in ids, "Duplicate episode ID")
            ids.add(key)
            title = f"Episode from {stamp:%Y-%m-%d at %H:%M} UTC" if stamp else f"Undated episode {i}"
            # A withheld fact must still pass all validation, including ID uniqueness.
            if key not in held:
                episodes.append(dict(fact, showID=show_id, title=title, summary=""))
        if held:
            require(held <= {f["id"] for f in facts}, "Missing reviewed episode in pinned capture")
            row.update(editorialExclusions=sorted(held), exception=reason)
        row.update(count=len(facts) - len(held), commentID=show["commentID"])
        inventory.append(row)
    require(sample or list(shows) == [s["showID"] for s in inventory], "Incomplete or reordered capture")
    require(0 < len(episodes) <= 3 * len(shows), "Empty or oversized candidate")
    captured = max(s["captured"] for s in inventory)
    if reviewed is not None:
        ordinary = {episode["id"]: episode for episode in episodes}
        sources = {row["showID"]: row for row in inventory}
        for key in sorted(reviewed):
            episode, day = reviewed[key]
            captured = max(captured, day)
            if key in ordinary:
                prior = ordinary[key]
                require(dict(prior, title=episode["title"]) == episode, "Conflicting ordinary listing")
                prior["title"] = episode["title"]
            else:
                require(key not in ids, "Cannot restore a withheld listing")
                episodes.append(episode)
                sources[episode["showID"]]["count"] += 1
    seed = encode(dict(format=1, captured=captured, episodes=episodes))
    require(len(seed) <= 512 * 1024, "Seed exceeds 512 KiB")
    manifest = dict(format=1, captured=captured, catalogSHA256=sha256(catalog).hexdigest(),
                    frozenSHA256=sha256(frozen).hexdigest(), outputSHA256=sha256(seed).hexdigest(),
                    bytes=len(seed), listings=len(episodes), shows=len(inventory),
                    missing=[s["showID"] for s in inventory if not s["count"]],
                    distribution="Review pending. Generated labels only. No publisher text, images or audio.",
                    sources=inventory)

    if reviewed is not None:
        manifest.update(generatorVersion=2, addedListings=len(episodes) - len(ordinary), **hashes)
        manifest["distribution"] = "Separate maintainer approval required. Listing metadata only. No audio."

    def manifest_bytes():
        return (json.dumps(manifest, indent=2) + "\n").encode()

    # The reviewed manifest binds the exact catalog, frozen input, exclusions and seed.
    if reviewed is None and not sample and sha256(manifest_bytes()).hexdigest() == REVIEWED_MANIFEST:
        manifest["distribution"] = ("Approved 2026-12-15. Generated labels and public listing metadata only. "
                                    "No publisher text, images or audio.")
    return {"StarterCatalog.json": seed, "StarterManifest.json": manifest_bytes()}
