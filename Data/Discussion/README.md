# Ask HN snapshot review

[Issue 8, story 2A](https://github.com/johnymontana/better-podcasts/issues/8) protects
[D2](../../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn). Follow
Discover → Acquired → Hacker News → Shows mentioned in the
[Postcard thread](../../DesignSpike/Previews/thread.png). The local
[reader](../../README.md#offline-discussion) imports only the compact seed.
[ADR-0002](../../Docs/adr/0002-discussion-catalog.md)
still governs catalog eligibility.

## December 15, 2026

The [maintainer approval](2026-12-15/Review.md#catalog-approval--december-15-2026)
covers the [current pair](../CatalogRelease.sha256). The [discussion](2026-12-15/manifest.json)
has 518 positions, 401 contributors and 551 reviewed show links. Only 273
positive show links count toward recommendations. The [episode review](2026-12-15/episode-review.csv)
adds 56 confirmed and 45 possible associations across 59 items. Of 98
distinct targets, 92 have [starter listings](../../StarterCatalog/README.md)
and six are source-only. Item [50877348](https://news.ycombinator.com/item?id=50877348)
identifies Acquired’s Visa episode. The Mongol series remains unresolved.
The app omits usernames and original discussion text.

## December 14, 2026

The [input pins](2026-12-14/revision.json) match the exact 231,230-byte
[discussion audit](../../Docs/OfflineDiscovery.md). SHA-256 is
`b64b5aaaadd8b2df713934d7b0ba89e4f317c4211b2d7f2be5d282643e5b8c09`.
The original [story](https://news.ycombinator.com/item?id=50876124), 454 comment
positions and 357 distinct authors including the poster are accounted for.
All 455 items had authors and text at capture.

| Maintainer handoff | Result |
|---|---|
| [Provenance ledger](2026-12-14/provenance.csv) | 324 original shows. 310 kept their source, eight moved to better evidence and six were withdrawn. |
| [Review table](2026-12-14/review.csv) | 529 post/show pairs across 293 items including held spans. All 318 active shows have approved links at their 182 source IDs. |
| Approved classifications | 546 spans across 518 pairs. 271 positive, 91 neutral, 42 critical and 142 unclear. Four draft summaries withheld. |
| [Exceptions](2026-12-14/exceptions.json) | 60 quarantined spans. 28 unresolved or outside the catalog, 14 episode references without independent evidence and 18 other ambiguous or unrelated references. |
| [Manifest](2026-12-14/manifest.json) and [seed](2026-12-14/seed.json) | 518 links across 284 posts. 261 positive, 85 neutral, 30 critical and 142 unclear after grouping. No usernames, excerpts or episode references. |

The [December 15 approval](2026-12-14/Review.md#catalog-approval--december-15-2026)
covers this earlier revision. The [archived pins](2026-12-14/CatalogRelease.sha256)
record its original paths. The offline tests regenerate its starter from
the retained frozen extract before comparing both manifests and seeds.
Only positive links by
distinct contributors qualify for shared recommendations.

**D2 checks.** [50876509](https://news.ycombinator.com/item?id=50876509)
suggests both Acquired (`1050462261`) and Hardcore History (`173001861`).
[50877348](https://news.ycombinator.com/item?id=50877348) explicitly praises
both. The parent resolves HH. Visa and the Mongol series stay quarantined.
The seven literal Acquired mentions and two spelling variants include listening
counts and subscription lists. In
[50887799](https://news.ycombinator.com/item?id=50887799), compare a neutral
DOAC mention, mixed views on Lex Fridman and criticism of The Daily and
Vergecast. The Jefferson reference remains ambiguous.
The two distinct supporters of Acquired and Hardcore History are contributors 2 and 7.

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

For the December 14 regression, set `ARCHIVE` to the original private archive.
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
     --previous Data/Discussion/2026-12-15/seed.json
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

## Paired episode review

[ADR-0031](../../Docs/adr/0031-reviewed-episode-evidence.md) covers D2 source
review. [ADR-0032](../../Docs/adr/0032-mentioned-episode-listings.md) covers
D1 browsing and L1 queuing. Each approval covers only the exact files
in that review. With no episode ledger, the original build stays byte-identical.

Set `ARCHIVE` to the private HN tree, `REV` to a new review directory,
`RAW` to a private feed capture directory and `OUT` to a fresh staging
directory. Keep raw files outside the repository. Set `FROZEN` to
`StarterCatalog/Frozen.jsonl` for the usual selection. Run from the repository
root with Python 3.10+ and Xcode 26 for the [feed extraction](../../StarterCatalog/README.md#reviewed-episode-targets).

1. Use the same source bytes for both reviews. Keep the show review above,
   including its exclusions. Review the story, all replies and every earlier
   flagged span. Record coverage, exclusions and any changes to the original
   evidence. Write `episode-review.csv` with the exact [sample header](../../scripts/discussion/fixture/episodes/episode-review.csv).
   Use the same character offsets as the show review and a distinct candidate
   key for each possibility within a span. Specify the direct parent for
   dependent replies. A missing, deleted or unattributed source cannot support
   a link. A dependent link also requires the parent's approved show mention.
2. Check the active show, publisher's episode page, identity and permission
   to distribute the facts and label. Mark unresolved leads `candidate` or
   `quarantine`. Only `approved` rows may appear in the candidate. Use
   `confirmed` for an unambiguous match or `possible` with a short reviewed
   explanation. Keep review reasons out of the seed. Use plain text up to 240 characters for
   each label and explanation, with no links or markup. Credit no extra show
   votes. For `unavailable` give the exclusion in `reason` and retain any known
   ID only in review. A source-only entry needs its own public publisher page.
3. Start `revision.json` with the four legacy fields. Add `episodeReviewSHA256`
   for the episode ledger and `frozenSHA256` for the ordinary extract. Freeze
   the additional targets, check them independently and add `episodeFactsSHA256`
   for the resulting file. See the [complete pins](../../scripts/discussion/fixture/episodes/revision.json).

```sh
shasum -a 256 "$ARCHIVE" BetterPodcasts/Resources/Catalog.json "$REV/review.csv" "$REV/episode-review.csv" "$FROZEN"
scripts/starter-catalog targets "$REV" --raw "$RAW" --review "$REV"
shasum -a 256 "$REV/episode-facts.jsonl"
```

### Hypothetical preview

Use `--preview` only with a fully inspected candidate set. In both ledgers,
mark every unresolved or excluded row `quarantine`. Supply the independently
checked facts for the proposed targets and pin all seven revision fields,
including the exact candidate ledgers. This command checks the original hashes
and simulates accepting every `candidate` in memory. It never edits the review.
The manifest's `preview` field identifies hypothetical output and retains
the original ledger digests. The revision binds the projected ledgers.
Never distribute this output or use its digest for approval.

```sh
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/preview" --frozen "$FROZEN" --preview
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/repeat" --frozen "$FROZEN" --preview
diff -ru "$OUT/preview" "$OUT/repeat"
```

Before seeking distribution approval, finish the individual reviews, freeze
the final eligible targets and update the pins. Build without `--preview`.
The release command rejects the preview digest.

### Detached rebuild and approval

With those seven fields pinned, build twice offline. The paired builder
requires empty output directories. The private HN tree is required for
rechecking positions. The frozen extracts replace the private XML at this step.

```sh
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/first" --frozen "$FROZEN"
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/second" --frozen "$FROZEN"
diff -ru "$OUT/first" "$OUT/second"
shasum -a 256 "$OUT/first/manifest.json"
python3 -B scripts/discussion/test_snapshot.py
scripts/starter-catalog verify
```

Inspect `episodeSpans` across all statuses, `releasedAssociations` after
collapsing repeated post/target pairs, `byCertainty`, `uniqueTargets` and
`addedListings`. Verify every release row and exclusion. The discussion
manifest binds the input hashes, parser and generator versions, starter
manifest, both seeds and exceptions. Changing only certainty changes the
revision even if the starter bytes stay identical.

Have a maintainer record fresh approval of these exact files and the
manifest digest. Set `APPROVED_MANIFEST_SHA256` from that separate decision.
Never derive approval from a local build or a ledger status. Only after approval,
stage a byte-identical copy for promotion.

```sh
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/release" --frozen "$FROZEN" --release "$APPROVED_MANIFEST_SHA256"
diff -ru "$OUT/first" "$OUT/release"
```

A mismatch stops staging before writing files. Neither command edits the
active bundle, [release pins](../CatalogRelease.sha256) or approval record.
Promote the reviewed starter files, discussion revision and release pins
together in a separately reviewed change. Keep the old audit reproducible.
The [synthetic pair](../../scripts/discussion/fixture/episodes/) and its
withdrawal case stay outside Release.
