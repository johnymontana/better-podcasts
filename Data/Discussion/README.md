# Ask HN snapshot review

[Issue 8, story 2A](https://github.com/johnymontana/better-podcasts/issues/8) protects
[D2](../../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn). Follow
Discover → Acquired → Hacker News → Shows mentioned in the
[Postcard thread](../../DesignSpike/Previews/thread.png). The current player opens
a public item from show detail. This off-device work neither changes the app nor
imports prototype content. [ADR-0002](../../Docs/adr/0002-discussion-catalog.md)
still governs catalog eligibility.

## December 14, 2026

The [input pins](2026-12-14/revision.json) match the exact 231,230-byte
[discussion audit](../../Docs/OfflineDiscovery.md). SHA-256 is
`b64b5aaaadd8b2df713934d7b0ba89e4f317c4211b2d7f2be5d282643e5b8c09`.
The original [story](https://news.ycombinator.com/item?id=50876124), 454 comment
positions and 357 distinct authors including the poster are accounted for.
There was no second capture. All 455 items had authors and text at capture.

| Maintainer handoff | Result |
|---|---|
| [Review table](2026-12-14/review.csv) | 528 distinct post/show pairs across 288 items, including all 324 shows at their 183 original source IDs. Multiple spans can refer to the same pair. |
| Candidates | 536 spans with preliminary stances. 279 positive, 76 neutral, 45 critical and 136 unclear. Four original context drafts await approval. |
| [Exceptions](2026-12-14/exceptions.json) | 57 quarantined spans. 28 unresolved or outside the catalog, 14 episode or series references without independent evidence, 15 tentative show links. |
| [Manifest](2026-12-14/manifest.json) and [seed](2026-12-14/seed.json) | All raw text and usernames withheld. Positions and revision-local author numbers only. No approved mentions, episodes or recommendations. |

**Catalog review required.** Of the 324 original links, 314 have a candidate
at that item and 10 are held in `catalogReview`. Check the interview reference
for Popcast, the network name for a16z, OMR's abbreviation, the self-promotion
for Technically Qualified, and whether the host references identify Dan Snow’s
History Hit, Huberman Lab, Inner Cosmos, The Jefferson Fisher Podcast, David
Senra and Patrick Boyle On Finance. See `exclusions` for item IDs and reasons.
This review confers no permission to add shows, change the catalog, distribute
text or count supporters.

**D2 checks.** [50876509](https://news.ycombinator.com/item?id=50876509)
suggests both Acquired (`1050462261`) and Hardcore History (`173001861`).
[50877348](https://news.ycombinator.com/item?id=50877348) explicitly praises
both. The parent resolves HH. Visa and the Mongol series stay quarantined.
The seven literal Acquired mentions and two spelling variants include listening
counts and subscription lists. In
[50887799](https://news.ycombinator.com/item?id=50887799), compare a neutral
DOAC mention, mixed views on Lex Fridman and criticism of The Daily and
Vergecast. The Jefferson reference is held despite its favorable context.
These stances are proposals for review.

## Rebuild without networking

Use Python 3.10+ from the repository root. The [fixture](../../scripts/discussion/fixture)
contains original test prose and a small catalog subset. Its approval flags are
synthetic. CI builds twice and compares all bytes with the expected files. It
also checks the public audit hashes and source coverage without the archive.

```sh
python3 -B scripts/discussion/test_snapshot.py
fixture=scripts/discussion/fixture
python3 -B scripts/discussion/build.py "$fixture/tree.json" "$fixture" .build/hn-fixture \
  --catalog "$fixture/catalog.json"
diff -r "$fixture/expected" .build/hn-fixture
```

With the temporary audited archive available, set `ARCHIVE` to its local path.
The builder checks every input hash before writing. Compare only generated files.

```sh
rev=Data/Discussion/2026-12-14
python3 -B scripts/discussion/build.py "$ARCHIVE" "$rev" .build/hn
for file in manifest.json seed.json exceptions.json
do
  cmp "$rev/$file" ".build/hn/$file" || exit 1
done
```

## New revision and approval

1. If the archive is missing, capture a **separate** revision. Set `ARCHIVE` to a
   new private path outside the repository. The capture command fetches the
   nested Algolia tree for 50876124 once. Save its printed report alongside the
   new review. It lists added and removed IDs and those newly deleted or
   unavailable. Without a previous seed omit `--previous` and record the null
   comparison as unavailable. A disappeared ID alone cannot establish deletion.

   ```sh
   python3 -B scripts/discussion/capture.py "$ARCHIVE" \
     --previous Data/Discussion/2026-12-14/seed.json
   ```

2. Prepare a fresh `review.csv` in a new revision directory. Inspect the archived
   item and its parents. Use zero-based, end-exclusive Python character offsets
   into `html.unescape(item["text"])` including markup. For each explicit span
   match a case-insensitive title or verified HTTPS URL, then assess aliases.
   Use `reply` for an alias requiring the direct parent. Record the stable
   [catalog ID](../../BetterPodcasts/Resources/Catalog.json), method, stance,
   status, reason for nonliteral matches or exclusions, and optional independent
   context. Keep raw quotes, usernames and HTML out of the table. Leave the
   target blank for unresolved spans. Hold episode references as `episode` with
   no target. This format emits no episode edges. A future match requires
   independent publisher evidence for the show and specific episode.
3. Use `candidate` pending review or `quarantine` for exceptions. A maintainer
   must check the source, identity, stance and distribution rights before
   marking a span `approved`. Record sign-off in review. Keep ambiguous opinions
   `unclear` and distinguish a listening habit from a positive recommendation.
   An approved neutral or critical edge preserves context only. Every span
   for a post/show pair must be approved to release the edge. Mixed stances
   collapse to unclear. A dependent reply requires an approved parent match.
   The first span supplies the edge's method, offsets and optional context.
4. Write `revision.json` using the snapshot date and exact input hashes, following
   the [example](2026-12-14/revision.json). Regenerate with the build command
   above, using the new directory for both review and output. Version the
   manifest, review, exceptions and seed together. The revision digest includes
   the parser version, date and all three input hashes.

   ```sh
   shasum -a 256 "$ARCHIVE" BetterPodcasts/Resources/Catalog.json "$rev/review.csv"
   ```

The seed lists posts in preorder with zero-based sibling ordinals, parent ID,
creation time in Unix seconds and source state. A bare child ID preserves a
known unavailable position. Missing IDs, duplicate visits and broken parent
links fail validation. Author numbers are first-seen groups within **one**
revision. An absent author is null and cannot support an edge. Discard withdrawn
rows and contexts on each rebuild. Deleted and unavailable items retain their
positions without text, authors or edges. Replace the entire prior seed and
purge retired evidence and derived search data when integrating it in the app.
