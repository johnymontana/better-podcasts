# Starter catalog

[Issue #4, work item 1D](https://github.com/johnymontana/better-podcasts/issues/4)
supports [D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog).
On the [Discover](../DesignSpike/Previews/discover.png) → See all →
[show](../DesignSpike/Previews/show.png) → All episodes route, the title,
category and cover placeholder belong to the show. A listing supplies a label,
publication time when known and a duration. It makes no claim about local audio.
[Episode pages](../BetterPodcasts/Model/EpisodeRepository.swift) import the
listings locally. A separate test seed keeps simulator fixtures isolated.

**Approved December 15, 2026.** The [maintainer review](../Data/Discussion/2026-12-15/Review.md)
covers the exact starter catalog and manifest in both Debug and Release.
[Release builds](../project.yml) check the [approved digests](../Data/CatalogRelease.sha256)
and exclude test resources.
The manifest requires separate approval. The linked decision records it.
See [the reviewed listings decision](../Docs/adr/0032-mentioned-episode-listings.md) and
[the catalog rule](../Docs/adr/0002-discussion-catalog.md).

## Review inventory

The 2026-12-14 UTC capture originally yielded 916 listings across 306 of
324 shows. The [source review](../Data/Discussion/2026-12-14/Review.md)
removed six ambiguous shows and their 15 listings, improved eight source
links and corrected 15 BBC HTTPS routes without changing IDs. The generator
also withholds three unrelated season listings and a repeated clip. These
four holds apply to exact dates, XML hashes, shows and episode IDs.
The December 14 selection supplies 897 listings for 300 of 318 active shows.

The [December 15 review](../Data/Discussion/2026-12-15/Review.md) connects
92 listed episodes to discussion items, including 12 overlaps. It adds
80 listings in episode ID order. All 977 listings fit in 335,348 bytes of
the 512 KiB seed budget. Coverage remains 300 shows. Six source-only
references have no starter entry.

| Review material | Contents and disposition |
|---|---|
| [Catalog.json](../BetterPodcasts/Resources/Catalog.json) | Existing membership, feed URL and HN source. No new shows or endorsement claims. |
| [Frozen.jsonl](Frozen.jsonl) | One reduced factual extract per show in catalog order. Each records the feed URL, UTC capture date and SHA-256 of the raw response. Keep this build input outside the bundle. |
| [StarterCatalog.json](StarterCatalog.json) | Episode IDs, public HTTPS enclosure references, dates, durations, generated date labels or reviewed topic labels and blank summaries. Review public URLs and distribution scope again on refresh. |
| [StarterManifest.json](StarterManifest.json) | SHA-256 of the catalog, frozen extract and exact seed bytes, size, coverage and per-show inventory. Check each feed and its `commentID` against the [discussion](https://news.ycombinator.com/item?id=50876124). |
| [Sample](Sample/) | Project-authored parser and importer fixture for tests only. Its two catalog IDs and example.org URLs exercise the same format independently of the release. |

Use the approved labels. No permission is assumed for publisher episode titles,
summaries, transcripts, thumbnails or audio. None are included. Use the app's
existing cover placeholders. Retain neither raw feed XML nor private links in a
distribution. The public URLs may redirect through publisher analytics services.
The capture requests only feeds. The separate source review checked headers on upgraded URLs. Neither checks playback.

The manifest's `missing` lists every zero-coverage show. Match those IDs to
`sources` for the reason. One feed failed XML parsing in the frozen capture, 16 had
only withheld enclosures and one had only second-season listings.
Three shows yield two entries each. See `editorialExclusions` for the IDs
withheld from Hunting Warhead and Redbar. For every source,
`withheldURLs` counts URLs rejected before finding three candidates or reaching
the end of the feed. Exclude URL user information, opaque path tokens, fragments,
overlong links and query parameters outside the reviewed routing list. Keep
eligible URLs intact. Removing a parameter can change playback or identity.
The production parser already drops untitled items, invalid enclosures and
later repeats of the same show-scoped identity.

For each refresh, review the captured hashes, source mappings, exclusions,
URL parameters and distribution scope. Withhold disputed entries, regenerate
and record the reviewer, date, approved digests and exceptions. Only after
approval, stage the [reviewed pair](../Data/Discussion/README.md#detached-rebuild-and-approval)
and update the Release checksums. Keep the fixture exclusions.
Compare the packaged files to the approved bytes. A changed capture does
not inherit approval.

## Format 1

The bundle-relative names are `StarterCatalog.json` and
`StarterManifest.json`. The seed contains integer `format`, the most recent
UTC capture day `captured` (YYYY-MM-DD), and `episodes` in catalog order and
then [FeedClient](../BetterPodcasts/Services/FeedClient.swift) order for the
ordinary selection. Additional listings follow in episode ID order. Decode
[Episode](../BetterPodcasts/Model/Models.swift) with
`JSONDecoder.dateDecodingStrategy = .secondsSince1970`. Unknown dates are absent.
Duration is in seconds, with zero for unknown. Verify `outputSHA256` against the
exact bytes including the final newline. There is no user state in this format.

## Offline verification

Run from the repository root with Xcode 26 and Python 3.10 or later.
The verifier compiles the production parser locally, processes only the two
sample XML files plus the synthetic episode fixture and rebuilds the full
catalog from the frozen extracts and active discussion review. It
checks the committed bytes, approval scope, identity and enclosure cases, invalid
dates, duplicate IDs, unknown shows, unsafe URLs and unwanted fields. CI needs only the first
command. To compare two independent builds, run the remaining commands too.

```sh
scripts/starter-catalog verify
scripts/starter-catalog generate .build/starter/first
scripts/starter-catalog generate .build/starter/second
diff -ru .build/starter/first .build/starter/second
```

## Maintainer refresh

Only the first command contacts publishers. It downloads the reviewed catalog
feeds over HTTPS with six workers, a 30-second timeout and a 16 MiB cap per
feed. Keep `.build/starter/raw` private. The second command checks each raw
hash and runs the production parser to freeze up to three eligible entries
per show. Repeating it against the same capture requires no network.

```sh
python3 scripts/starter/capture.py
scripts/starter-catalog freeze .build/starter/refreshed
```

This produces the ordinary selection only. Review the new frozen input
and exclusions before building a new pair. Repeat offline verification
and independent review for every refresh. Never promote the test fixture
or the private capture.

## Reviewed episode targets

The existing approval covers the December files only. For a new D1, D2 and
L1 pair, follow [the paired review procedure](../Data/Discussion/README.md#paired-episode-review).
Use the same catalog for extraction and generation. `RAW` contains the
private XML and `capture.json` from the capture step, `REV` contains the new
review inputs and `OUT` is a fresh detached staging directory.

Inspect the publisher GUID or, when absent, the absolute audio URL in the
private capture. Record the exact show-scoped FeedClient ID in each approved
`listed` decision. The extractor checks the catalog, ledger and XML hashes
and finds the ID in the full parser output, including items after the first
three. Titles never establish a match. An unavailable decision retains
publisher provenance and an optional date. The public fact excludes its
audio URL and ID. Check disputed entries and unsafe routes before freezing.
For Apple Podcasts episode pages use the exact public form
`https://podcasts.apple.com/us/podcast/id123?i=456` with the matching numeric
show ID and episode number. The `i` parameter remains excluded on audio URLs.

```sh
scripts/starter-catalog targets "$REV" --raw "$RAW" --review "$REV"
shasum -a 256 "$REV/episode-facts.jsonl"
```

Review and pin that digest before [building the pair twice](../Data/Discussion/README.md#detached-rebuild-and-approval).
The ordinary `Frozen.jsonl` stays unchanged. For each approved association
the generator reuses a matching listing or appends the missing ID in sorted
order. Both groups use independently written labels with blank summaries.
The format 1 starter stays within 512 KiB. Generator version 2 adds review
and fact digests and `addedListings` to the manifest. Its final
`addedListings` entries are the additions. Per-show counts cover the union.
The manifest makes no distribution decision.

To exercise the same commands offline with [synthetic inputs](../scripts/discussion/fixture/episodes/),
use an empty `OUT`. This check needs no real capture or approval.

```sh
fixture=scripts/discussion/fixture/episodes
scripts/starter-catalog targets "$OUT/extract" --raw "$fixture/raw" --review "$fixture" --catalog "$fixture/catalog.json"
cmp "$fixture/episode-facts.jsonl" "$OUT/extract/episode-facts.jsonl"
python3 -B scripts/discussion/build.py "$fixture/tree.json" "$fixture" "$OUT/pair" --catalog "$fixture/catalog.json" --frozen "$fixture/Frozen.jsonl"
diff -ru "$fixture/expected" "$OUT/pair"
```
