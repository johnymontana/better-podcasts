"""Offline tests. The tiny tree is original test prose, not an HN export."""
from collections import Counter
import csv
from hashlib import sha256
import json
from pathlib import Path
import unittest

from build import build, parse
from capture import changes

FIXTURE = Path(__file__).with_name("fixture")
ROOT = Path(__file__).resolve().parents[2]
AUDIT = ROOT / "Data/Discussion/2026-12-14"
CATALOG = ROOT / "BetterPodcasts/Resources/Catalog.json"
STARTER = ROOT / "StarterCatalog"


class SnapshotTests(unittest.TestCase):
    def setUp(self):
        self.source = (FIXTURE / "tree.json").read_bytes()
        self.catalog = (FIXTURE / "catalog.json").read_bytes()
        self.review = (FIXTURE / "review.csv").read_bytes()
        self.revision = json.loads((FIXTURE / "revision.json").read_bytes())

    def generate(self):
        return build(self.source, self.catalog, self.review, self.revision)

    def test_reproducible(self):
        result = self.generate()
        self.assertEqual(result, self.generate())
        self.assertEqual(result, {file.name: file.read_bytes()
                                  for file in (FIXTURE / "expected").iterdir()})
        seed = json.loads(result["seed.json"])
        self.assertNotIn(b"redact", result["seed.json"])
        self.assertNotIn(b"fixture-user", result["seed.json"])
        self.assertNotIn(b"Visa", result["seed.json"])
        self.assertNotIn(b"delete-me", result["seed.json"])
        posts = {post["id"]: post for post in seed["posts"]}
        self.assertEqual([50876124, 50876509, 50877348, 12, 50876597, 13, 14, 15, 16], list(posts))
        self.assertEqual(posts[50877348]["parent"], 50876509)
        self.assertEqual(posts[13]["ordinal"], 1)
        self.assertIsNone(posts[13]["author"])
        self.assertEqual("deleted", posts[13]["state"])
        self.assertEqual("unavailable", posts[15]["state"])
        self.assertEqual(posts[50876509]["author"], posts[12]["author"])
        self.assertEqual(2, seed["authorCount"])
        self.assertEqual([(50876509, "1050462261", "positive"),
                          (50876509, "173001861", "positive"),
                          (50877348, "1050462261", "positive"),
                          (50877348, "173001861", "positive"),
                          (12, "1050462261", "neutral"),
                          (12, "173001861", "critical"),
                          (50876597, "394775318", "positive")],
                         [(m["post"], m["show"], m["stance"]) for m in seed["mentions"]])

    def test_reviewed_aliases(self):
        seed = json.loads(self.generate()["seed.json"])
        self.assertEqual([(50876509, "positive"), (12, "critical")],
                         [(m["post"], m["stance"]) for m in seed["mentions"]
                          if m["method"] == "alias" and m["show"] == "173001861"])
        self.assertFalse(any(m["post"] == 16 or m["show"] == "430333725" for m in seed["mentions"]))

    def test_withdrawal_and_comparison(self):
        before = json.loads(self.generate()["seed.json"])
        source = json.loads(self.source)
        source["children"][0]["deleted"] = True
        source["children"].pop(3)
        source["children"].append(17)
        self.source = json.dumps(source).encode()
        with self.assertRaisesRegex(ValueError, "source"):
            self.generate()
        self.revision["sourceSHA256"] = sha256(self.source).hexdigest()
        result = self.generate()
        after = json.loads(result["seed.json"])
        self.assertNotEqual(before["revision"], after["revision"])
        self.assertNotIn(b"pair", result["seed.json"])
        self.assertEqual((FIXTURE / "withdrawn.json").read_bytes(), result["seed.json"])
        self.assertEqual([50877348, 12, 12, 50876597], [m["post"] for m in after["mentions"]])
        self.assertEqual({"added": [17], "removed": [15], "deleted": [50876509],
                          "unavailable": [17]}, changes(before, after["posts"]))
        self.assertIsNone(changes(None, after["posts"]))

    def test_invalid_tree(self):
        for field, value in [("parent_id", 42), ("id", 50876124), ("id", 15),
                             ("story_id", 42), ("children", None)]:
            with self.subTest(field=field, value=value), self.assertRaises(ValueError):
                tree = json.loads(self.source)
                tree["children"][0][field] = value
                parse(tree)

    def test_hashes(self):
        for name in ("sourceSHA256", "catalogSHA256", "reviewSHA256"):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                build(self.source, self.catalog, self.review, {**self.revision, name: "0" * 64})

    def test_mixed_mentions_of_one_show_do_not_vote(self):
        source = self.source.replace(
            b"Avoid Hardcore History.", b"Avoid Hardcore History. Acquired!")
        review = self.review + b"12,41,49,1050462261,title,positive,approved,,\n"
        revision = {**self.revision, "sourceSHA256": sha256(source).hexdigest(),
                    "reviewSHA256": sha256(review).hexdigest()}
        result = build(source, self.catalog, review, revision)
        edges = json.loads(result["seed.json"])["mentions"]
        self.assertEqual(["unclear"], [m["stance"] for m in edges
                                      if m["post"] == 12 and m["show"] == "1050462261"])

    def test_mapping(self):
        for old, new in [(b"1050462261", b"unknown"), (b"positive", b"yes"),
                         (b"quarantine", b"approved"), (b"0,8,", b"0,7,"),
                         (b"reply", b"title")]:
            with self.subTest(new=new), self.assertRaises(ValueError):
                review = self.review.replace(old, new)
                build(self.source, self.catalog, review,
                      {**self.revision, "reviewSHA256": sha256(review).hexdigest()})


class AuditTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads(CATALOG.read_bytes())
        self.seed = json.loads((AUDIT / "seed.json").read_bytes())
        with (AUDIT / "review.csv").open(encoding="utf-8", newline="") as file:
            self.rows = list(csv.DictReader(file))

    def test_audited_metadata_without_private_archive(self):
        revision = json.loads((AUDIT / "revision.json").read_bytes())
        manifest = json.loads((AUDIT / "manifest.json").read_bytes())
        for name, file in [("catalogSHA256", CATALOG), ("reviewSHA256", AUDIT / "review.csv")]:
            self.assertEqual(revision[name], sha256(file.read_bytes()).hexdigest())
        self.assertEqual(revision["sourceSHA256"],
                         "b64b5aaaadd8b2df713934d7b0ba89e4f317c4211b2d7f2be5d282643e5b8c09")
        for key, value in revision.items():
            self.assertEqual(manifest[key], value)
        for file, digest in manifest["outputs"].items():
            self.assertEqual(digest, sha256((AUDIT / file).read_bytes()).hexdigest())
        seed = self.seed
        self.assertEqual(seed["revision"], manifest["revision"])
        self.assertEqual((455, 357), (len(seed["posts"]), seed["authorCount"]))
        self.assertEqual(455, len({p["id"] for p in seed["posts"]}))
        self.assertEqual(set(range(1, 358)), {p["author"] for p in seed["posts"]})
        self.assertEqual({"story", "revision", "authorCount", "posts", "mentions"}, set(seed))
        for post in seed["posts"]:
            self.assertEqual({"id", "parent", "ordinal", "created", "author", "state"}, set(post))
        self.assertEqual((0, 518), (manifest["rawTextsReleased"], manifest["releasedMentions"]))
        self.assertEqual({"approved": 546, "quarantine": 60}, manifest["reviewSpans"])
        self.assertEqual(manifest["reviewSpans"], Counter(r["status"] for r in self.rows))

    def test_only_reviewed_pairs_are_in_the_release(self):
        pairs = {}
        held = set()
        for row in self.rows:
            key = (int(row["post"]), row["show"])
            if row["status"] == "approved":
                pairs.setdefault(key, []).append(row)
            else:
                held.add(key)
        self.assertEqual(14, sum(r["method"] == "episode" for r in self.rows))
        mentions = self.seed["mentions"]
        self.assertEqual(518, len(mentions))
        self.assertEqual(set(pairs) - held, {(m["post"], m["show"]) for m in mentions})
        self.assertEqual({"positive": 261, "neutral": 85, "critical": 30, "unclear": 142},
                         Counter(m["stance"] for m in mentions))
        for m in mentions:
            rows = pairs[m["post"], m["show"]]
            first = rows[0]
            stances = {r["stance"] for r in rows}
            self.assertEqual({"post": int(first["post"]), "show": first["show"], "method": first["method"],
                              "start": int(first["start"]), "end": int(first["end"]),
                              "stance": first["stance"] if len(stances) == 1 else "unclear"}, m)
        self.assertTrue({(show["commentID"], show["id"]) for show in self.catalog}
                        <= {(m["post"], m["show"]) for m in mentions})

    def test_release_pins_match_both_manifests_and_bundled_bytes(self):
        pins = (ROOT / "Data/CatalogRelease.sha256").read_text().splitlines()
        files = [CATALOG, STARTER / "StarterCatalog.json", STARTER / "StarterManifest.json",
                 AUDIT / "seed.json", AUDIT / "manifest.json"]
        self.assertEqual([f"{sha256(f.read_bytes()).hexdigest()}  {f.relative_to(ROOT)}" for f in files], pins)
        manifest = json.loads((STARTER / "StarterManifest.json").read_bytes())
        self.assertTrue(manifest["distribution"].startswith("Approved 2026-12-15."))
        self.assertEqual(sha256((STARTER / "Frozen.jsonl").read_bytes()).hexdigest(), manifest["frozenSHA256"])

    def test_stance_and_quarantine(self):
        rows = self.rows
        self.assertEqual({"positive", "neutral", "critical", "unclear"},
                         {r["stance"] for r in rows if r["status"] == "approved"})
        self.assertEqual({"neutral", "critical", "unclear"},
                         {r["stance"] for r in rows if r["post"] == "50887799"})
        self.assertEqual([("", "unclear", "quarantine", "host-spelling")],
                         [(r["show"], r["stance"], r["status"], r["reason"]) for r in rows
                          if r["post"] == "50887799" and r["start"] == "485"])
        self.assertEqual({("1050462261", "positive"), ("173001861", "positive")},
                         {(r["show"], r["stance"]) for r in rows if r["post"] == "50877348" and r["show"]})
        self.assertEqual({("1625932222", "neutral"), ("6831799358", "neutral")},
                         {(r["show"], r["stance"]) for r in rows if r["reason"] == "self-promotion"})
        self.assertEqual({("", "quarantine")},
                         {(r["show"], r["status"]) for r in rows if r["method"] == "episode"})

    def test_catalog_provenance(self):
        with (AUDIT / "provenance.csv").open(encoding="utf-8", newline="") as file:
            ledger = list(csv.DictReader(file))
        self.assertEqual(324, len(ledger))
        self.assertEqual(324, len({r["show"] for r in ledger}))
        active = {r["show"]: r for r in ledger if r["activePost"]}
        self.assertEqual({"1042631089", "842818711", "1056312052", "1754592060", "1836497887", "1081584611"},
                         {r["show"] for r in ledger if not r["activePost"]})
        self.assertEqual(318, len(self.catalog))
        self.assertEqual(set(active), {s["id"] for s in self.catalog})
        self.assertEqual(8, sum(r["reason"] == "stronger-source" for r in ledger))
        self.assertEqual("50880470", active["1545953110"]["activePost"])
        self.assertEqual([], json.loads((AUDIT / "exceptions.json").read_bytes())["catalogReview"])
        parents = {str(p["id"]): str(p["parent"]) for p in self.seed["posts"]}
        approved = {(r["show"], r["post"], r["method"], r["stance"])
                      for r in self.rows if r["status"] == "approved"}
        pairs = {(show, post) for show, post, _, _ in approved}
        for show, post, method, _ in approved:
            self.assertIn(show, active)
            self.assertIn(post, parents)
            if method == "reply":
                self.assertIn((show, parents[post]), pairs)
        for r in ledger:
            self.assertIn(r["originalPost"], parents)
            self.assertRegex(r["feedSHA256"], r"^[0-9a-f]{64}$")
            if not r["activePost"]:
                self.assertTrue(any(m["post"] == r["originalPost"] and m["status"] == "quarantine"
                                    and not m["show"] and m["reason"] == r["reason"] for m in self.rows))
        for show in self.catalog:
            r = active[show["id"]]
            self.assertEqual((show["title"], show["commentID"]), (r["title"], int(r["activePost"])))
            self.assertEqual("retained" if r["originalPost"] == r["activePost"] else "stronger-source", r["reason"])
            self.assertIn((r["show"], r["activePost"], r["method"], r["stance"]), approved)

    def test_starter_omits_withdrawn_shows_and_disputed_recordings(self):
        manifest = json.loads((STARTER / "StarterManifest.json").read_bytes())
        data = (STARTER / "StarterCatalog.json").read_bytes()
        self.assertEqual(sha256(CATALOG.read_bytes()).hexdigest(), manifest["catalogSHA256"])
        self.assertEqual(sha256(data).hexdigest(), manifest["outputSHA256"])
        self.assertEqual([(s["id"], s["feed"], s["commentID"]) for s in self.catalog],
                         [(s["showID"], s["feed"], s["commentID"]) for s in manifest["sources"]])
        episodes = json.loads(data)["episodes"]
        self.assertEqual(897, len(episodes))
        self.assertEqual(Counter(e["showID"] for e in episodes),
                         {s["showID"]: s["count"] for s in manifest["sources"] if s["count"]})
        held = {s["showID"]: s["editorialExclusions"] for s in manifest["sources"] if "editorialExclusions" in s}
        self.assertEqual({"1480270157": 3, "redbar": 1}, {key: len(ids) for key, ids in held.items()})
        excluded = {episode for ids in held.values() for episode in ids}
        self.assertEqual(4, len(excluded))
        with (STARTER / "Frozen.jsonl").open(encoding="utf-8") as file:
            frozen = {fact["id"] for row in map(json.loads, file) for fact in row["facts"]}
        self.assertEqual(901, len(frozen))
        self.assertEqual(frozen - excluded, {e["id"] for e in episodes})


if __name__ == "__main__":
    unittest.main()
