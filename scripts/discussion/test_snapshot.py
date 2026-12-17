"""Offline tests. The tiny tree is original test prose, not an HN export."""
from collections import Counter
import csv
from hashlib import sha256
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest

from build import build, encode, parse
from capture import changes
from starter.catalog import generate, public_url
from starter.episodes import publisher_url

FIXTURE = Path(__file__).with_name("fixture")
ROOT = Path(__file__).resolve().parents[2]
AUDIT = ROOT / "Data/Discussion/2026-12-14"
RELEASE = ROOT / "Data/Discussion/2026-12-15"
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


class EpisodeTests(unittest.TestCase):
    directory = FIXTURE / "episodes"

    def setUp(self):
        self.inputs = {name: (self.directory / path).read_bytes() for name, path in {
            "source": "tree.json", "catalog": "catalog.json", "review": "review.csv",
            "ledger": "episode-review.csv", "facts": "episode-facts.jsonl", "frozen": "Frozen.jsonl"
        }.items()}
        self.revision = json.loads((self.directory / "revision.json").read_bytes())

    def generate(self, **changes):
        pins = dict(ledger="episodeReviewSHA256", facts="episodeFactsSHA256", review="reviewSHA256",
                    frozen="frozenSHA256")
        amended = {pins[k]: sha256(data).hexdigest() for k, data in changes.items()}
        return build(**{**self.inputs, **changes}, revision={**self.revision, **amended})

    def compare(self, directory):
        result = self.generate()
        self.assertEqual(result, self.generate())
        self.assertEqual(result, {f.name: f.read_bytes() for f in (directory / "expected").iterdir()})
        manifest = json.loads(result["manifest.json"])
        for name, digest in manifest["outputs"].items():
            self.assertEqual(digest, sha256(result[name]).hexdigest())
        seed = json.loads(result["seed.json"])
        self.assertEqual(seed["starterSHA256"], manifest["outputs"]["StarterCatalog.json"])
        self.assertEqual(seed["revision"], sha256(encode(dict(self.revision, parserVersion=2,
                         generatorVersion=2, starterSHA256=seed["starterSHA256"]))).hexdigest())
        return seed, manifest, json.loads(result["StarterCatalog.json"])["episodes"]

    def test_two_groups_one_listing_per_id(self):
        seed, manifest, episodes = self.compare(self.directory)
        self.assertEqual((7, 6, 5, 3), tuple(manifest[k] for k in
                         ("episodeSpans", "releasedAssociations", "uniqueTargets", "addedListings")))
        self.assertEqual({"confirmed": 4, "possible": 2}, manifest["byCertainty"])
        self.assertEqual(2, len(seed["mentions"]))
        edges = seed["episodeMentions"]
        self.assertEqual([(2, 15), (2, 31), (3, 13), (3, 13), (4, 14), (4, 28)],
                         [(e["post"], e["start"]) for e in edges])
        self.assertEqual(edges[0]["episodeID"], edges[2]["episodeID"])
        self.assertTrue(all(e["parent"] == 2 and e["explanation"] for e in edges[2:4]))
        self.assertEqual("unavailable", edges[4]["listing"])
        self.assertNotIn("episodeID", edges[4])
        self.assertNotIn("references", seed)
        ids = [e["id"] for e in episodes]
        self.assertEqual(9, len(set(ids)))
        self.assertEqual(9, len(ids))
        self.assertEqual([f["id"] for line in self.inputs["frozen"].splitlines()
                          for f in json.loads(line)["facts"]], ids[:6])
        self.assertEqual(sorted(e["episodeID"] for e in (edges[0], edges[3], edges[5])), ids[6:])
        self.assertEqual("First trip of the day", episodes[0]["title"])
        for show in ("atlas", "port"):
            expected = sha256((show + "\0old").encode()).hexdigest()
            self.assertIn((show, expected, "Lights at the harbor"),
                          [(e["showID"], e["id"], e["title"]) for e in episodes])
        self.assertTrue(all(e["summary"] == "" for e in episodes))
        for private in ("fixture-user", "Private enclosure", "Publisher prose", "lost.mp3",
                        "private.invalid", "Checked identity", sha256(b"port\0lost").hexdigest()):
            self.assertNotIn(private, json.dumps([seed, episodes]))

    def test_withdrawing_parent_removes_dependent_targets_only(self):
        withdrawn = self.directory / "withdrawal"
        self.inputs.update(source=(withdrawn / "tree.json").read_bytes(),
                           ledger=(withdrawn / "episode-review.csv").read_bytes())
        self.revision = json.loads((withdrawn / "revision.json").read_bytes())
        seed, manifest, episodes = self.compare(withdrawn)
        self.assertEqual([4, 4], [e["post"] for e in seed["episodeMentions"]])
        self.assertEqual((1, 7), (manifest["addedListings"], len(episodes)))
        self.assertTrue(episodes[0]["title"].startswith("Episode from "))

    def test_apple_episode_identifier_is_show_specific_and_never_a_route_parameter(self):
        show = {"id": "123", "feed": "https://example.org/podcast"}
        page = "https://podcasts.apple.com/us/podcast/id123?i=456"
        self.assertTrue(publisher_url(page, show))
        self.assertFalse(publisher_url(page.replace("123", "321"), show))
        self.assertFalse(publisher_url(page + "&token=private", show))
        self.assertFalse(public_url(page))
        self.assertFalse(publisher_url("https://example.org/lost.mp3", show))

    def test_invalid_reviews_and_facts(self):
        for key, replacements in {
            "ledger": [(b"2,44,57", b"2,44,500"), (b",atlas,name", b",other,name"),
                       (b",reply,2,", b",reply,4,"), (b",reply,2,", b",reply,,"),
                       (b"The guest appeared twice.", b""), (b",approved,", b",candidate,"),
                       (b",confirmed,,", b",possible,Uncertain,"),
                       (b"Lights at the harbor", b"Contradiction"), (b"approved", b"yes"),
                       (b"https://example.org", b"https://user@example.org"),
                       (self.revision["sourceSHA256"].encode(), b"0" * 64)],
            "facts": [(b"old.mp3", b"old.mp3?token=x"), (b"atlas/old\"", b"atlas/changed\""),
                      (b"atlas.rss", b"other.rss"), (b'"showID":"atlas"', b'"showID":"port"'),
                      (b'"publisher":"https://example.org/port/lost"',
                       b'"publisher":"https://example.org/port/lost","audioURL":"https://example.org/lost.mp3"')]
        }.items():
            for old, new in replacements:
                with self.subTest(old=old, new=new):
                    self.assertIn(old, self.inputs[key])
                    with self.assertRaises(ValueError):
                        self.generate(**{key: self.inputs[key].replace(old, new, 1)})
        with self.assertRaises(ValueError):
            self.generate(facts=self.inputs["facts"] * 2)

    def test_hypothetical_preview_rebinds_both_ledgers_without_releasing_them(self):
        inputs = dict(self.inputs)
        inputs["review"] = inputs["review"].replace(b",approved,", b",candidate,")
        held = inputs["ledger"].replace(b",candidate,Unresolved", b",quarantine,Unresolved")
        inputs["ledger"] = held.replace(b",approved,", b",candidate,")
        with self.assertRaisesRegex(ValueError, "reviewSHA256"):
            build(**inputs, revision=self.revision, preview=True)
        revision = dict(self.revision, reviewSHA256=sha256(inputs["review"]).hexdigest(),
                        episodeReviewSHA256=sha256(inputs["ledger"]).hexdigest())
        with self.assertRaisesRegex(ValueError, "publisher evidence"):
            build(**inputs, revision=revision)
        files = build(**inputs, revision=revision, preview=True)
        self.assertEqual(files, build(**inputs, revision=revision, preview=True))
        manifest = json.loads(files["manifest.json"])
        for name in ("reviewSHA256", "episodeReviewSHA256"):
            self.assertEqual(manifest["preview"][name], revision[name])
            self.assertNotEqual(manifest[name], revision[name])
        self.assertEqual(6, manifest["releasedAssociations"])
        self.assertEqual(2, manifest["releasedMentions"])

    def test_revision_and_approval_cover_exact_pair(self):
        for name in ("episodeReviewSHA256", "episodeFactsSHA256", "frozenSHA256"):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                build(**self.inputs, revision={**self.revision, name: "0" * 64})
        before = self.generate()
        after = self.generate(ledger=self.inputs["ledger"].replace(
            b"possible,The guest appeared twice.,", b"confirmed,,", 1))
        self.assertEqual(before["StarterCatalog.json"], after["StarterCatalog.json"])
        self.assertNotEqual(json.loads(before["seed.json"])["revision"], json.loads(after["seed.json"])["revision"])
        self.assertNotIn(b"Approved", after["StarterManifest.json"])
        with TemporaryDirectory() as temp:
            output = Path(temp) / "release"
            command = [sys.executable, "-B", Path(__file__).with_name("build.py"),
                       self.directory / "tree.json", self.directory, output,
                       "--catalog", self.directory / "catalog.json", "--frozen", self.directory / "Frozen.jsonl",
                       "--release"]
            failed = subprocess.run(command + [sha256(after["manifest.json"]).hexdigest()], capture_output=True)
            self.assertIn(b"Approved manifest digest mismatch", failed.stderr)
            self.assertFalse(output.exists())
            subprocess.run(command + [sha256(before["manifest.json"]).hexdigest()], capture_output=True, check=True)
            self.assertEqual(before, {f.name: f.read_bytes() for f in output.iterdir()})


class AuditTests(unittest.TestCase):
    def setUp(self):
        self.catalog = json.loads(CATALOG.read_bytes())
        self.seed = json.loads((AUDIT / "seed.json").read_bytes())
        self.ordinary = generate((STARTER / "Frozen.jsonl").read_bytes(), CATALOG.read_bytes())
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

    def test_december_14_release_pins_match_original_inputs(self):
        pins = (AUDIT / "CatalogRelease.sha256").read_text().splitlines()
        files = [CATALOG, STARTER / "StarterCatalog.json", STARTER / "StarterManifest.json",
                 AUDIT / "seed.json", AUDIT / "manifest.json"]
        original = [self.ordinary[f.name] if f.parent == STARTER else f.read_bytes() for f in files]
        self.assertEqual([f"{sha256(data).hexdigest()}  {f.relative_to(ROOT)}" for f, data in zip(files, original)], pins)
        manifest = json.loads(self.ordinary["StarterManifest.json"])
        self.assertTrue(manifest["distribution"].startswith("Approved 2026-12-15."))
        self.assertEqual(sha256((STARTER / "Frozen.jsonl").read_bytes()).hexdigest(), manifest["frozenSHA256"])

    def test_release_pins_match_both_manifests_and_bundled_bytes(self):
        pins = (ROOT / "Data/CatalogRelease.sha256").read_text().splitlines()
        files = [CATALOG, STARTER / "StarterCatalog.json", STARTER / "StarterManifest.json",
                 RELEASE / "seed.json", RELEASE / "manifest.json"]
        self.assertEqual([f"{sha256(f.read_bytes()).hexdigest()}  {f.relative_to(ROOT)}" for f in files], pins)
        # The approved packet binds both seeds, both manifests, the catalog and the audit exclusions.
        data = (RELEASE / "manifest.json").read_bytes()
        self.assertEqual("d6887135d817f1af6125a03c59996b06aa18459105fde5e152fe297dd0a280ef", sha256(data).hexdigest())
        manifest = json.loads(data)
        self.assertNotIn("preview", manifest)
        self.assertEqual(0, manifest["rawTextsReleased"])
        for file, digest in manifest["outputs"].items():
            directory = STARTER if file.startswith("Starter") else RELEASE
            self.assertEqual(digest, sha256((directory / file).read_bytes()).hexdigest())
        revision = json.loads((RELEASE / "revision.json").read_bytes())
        self.assertEqual("756522f014028330a24463b91d510e9f9651fc2d809f3aa2c325350750884a05", revision["sourceSHA256"])
        for key, value in revision.items():
            self.assertEqual(value, manifest[key])
        for key, file in [("review", RELEASE / "review.csv"), ("episodeReview", RELEASE / "episode-review.csv"),
                          ("episodeFacts", RELEASE / "episode-facts.jsonl"), ("frozen", STARTER / "Frozen.jsonl"),
                          ("catalog", CATALOG)]:
            self.assertEqual(revision[key + "SHA256"], sha256(file.read_bytes()).hexdigest())

    def test_approved_pair_keeps_the_ordinary_selection_and_all_exclusions(self):
        seed = json.loads((RELEASE / "seed.json").read_bytes())
        manifest = json.loads((RELEASE / "manifest.json").read_bytes())
        self.assertEqual(manifest["revision"], seed["revision"])
        self.assertEqual((518, 401), (len(seed["posts"]), seed["authorCount"]))
        self.assertTrue(all(set(post) == {"id", "parent", "ordinal", "created", "author", "state"}
                            for post in seed["posts"]))
        self.assertEqual(551, len(seed["mentions"]))
        self.assertEqual({"positive": 273, "neutral": 98, "critical": 34, "unclear": 146},
                         Counter(m["stance"] for m in seed["mentions"]))
        self.assertTrue(all(set(m) == {"post", "show", "method", "start", "end", "stance"}
                            for m in seed["mentions"]))
        self.assertTrue({(m["post"], m["show"], m["stance"]) for m in self.seed["mentions"]}
                        <= {(m["post"], m["show"], m["stance"]) for m in seed["mentions"]})
        self.assertEqual({"approved": 580, "quarantine": 97}, manifest["reviewSpans"])
        with (RELEASE / "episode-review.csv").open(encoding="utf-8", newline="") as file:
            rows = list(csv.DictReader(file))
        self.assertEqual({"approved": 105, "quarantine": 75}, Counter(r["status"] for r in rows))
        links = seed["episodeMentions"]
        self.assertEqual(101, len(links))
        self.assertEqual({(int(r["post"]), r["show"], r["publisher"], r["certainty"], r["listing"])
                          for r in rows if r["status"] == "approved"},
                         {(m["post"], m["show"], m["publisher"], m["certainty"], m["listing"]) for m in links})
        self.assertEqual({("confirmed", "listed"): 53, ("possible", "listed"): 42,
                          ("confirmed", "unavailable"): 3, ("possible", "unavailable"): 3},
                         Counter((m["certainty"], m["listing"]) for m in links))
        for link in links:
            self.assertEqual(link["listing"] == "listed", "episodeID" in link)
            self.assertEqual(link["certainty"] == "possible", bool(link.get("explanation")))
            self.assertTrue(set(link) <= {"post", "show", "start", "end", "publisher", "certainty", "label",
                                          "listing", "episodeID", "published", "parent", "explanation"})
        ids = {m["episodeID"] for m in links if "episodeID" in m}
        original = json.loads(self.ordinary["StarterCatalog.json"])["episodes"]
        starter = json.loads((STARTER / "StarterCatalog.json").read_bytes())["episodes"]
        before = {e["id"] for e in original}
        self.assertEqual((92, 12, 80), (len(ids), len(ids & before), len(ids - before)))
        self.assertEqual(977, len(starter))
        self.assertEqual([e["id"] for e in original] + sorted(ids - before), [e["id"] for e in starter])
        self.assertEqual(12, sum(a["title"] != b["title"] for a, b in zip(original, starter)))
        for a, b in zip(original, starter):
            self.assertEqual(dict(a, title=b["title"]) if a["id"] in ids else a, b)
        self.assertTrue(all(public_url(e["audioURL"]) and e["summary"] == "" for e in starter))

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
        manifest = json.loads(self.ordinary["StarterManifest.json"])
        data = self.ordinary["StarterCatalog.json"]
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
