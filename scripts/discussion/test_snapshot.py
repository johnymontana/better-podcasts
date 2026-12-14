"""Offline tests. The tiny tree is original test prose, not an HN export."""
import csv
from hashlib import sha256
import io
import json
from pathlib import Path
import unittest

from build import build, parse
from capture import changes

FIXTURE = Path(__file__).with_name("fixture")
AUDIT = Path(__file__).resolve().parents[2] / "Data/Discussion/2026-12-14"
CATALOG = Path(__file__).resolve().parents[2] / "BetterPodcasts/Resources/Catalog.json"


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
        seed = json.loads((AUDIT / "seed.json").read_bytes())
        self.assertEqual(seed["revision"], manifest["revision"])
        self.assertEqual((455, 357, []), (len(seed["posts"]), seed["authorCount"], seed["mentions"]))
        self.assertEqual(455, len({p["id"] for p in seed["posts"]}))
        self.assertEqual(set(range(1, 358)), {p["author"] for p in seed["posts"]})
        self.assertTrue(all("text" not in post for post in seed["posts"]))
        rows = list(csv.DictReader(io.StringIO((AUDIT / "review.csv").read_text(encoding="utf-8"))))
        pairs = {(row["show"], int(row["post"])) for row in rows if row["show"]}
        catalog = json.loads(CATALOG.read_bytes())
        self.assertEqual(324, len(catalog))
        self.assertTrue(all((s["id"], s["commentID"]) in pairs for s in catalog))
        self.assertTrue(all(row["status"] != "approved" for row in rows))
        self.assertEqual({"positive", "neutral", "critical", "unclear"},
                         {r["stance"] for r in rows if r["post"] == "50887799"})
        self.assertEqual({"1050462261", "173001861"},
                         {r["show"] for r in rows if r["post"] == "50877348" and r["show"]})


if __name__ == "__main__":
    unittest.main()
