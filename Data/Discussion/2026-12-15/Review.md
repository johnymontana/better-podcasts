# Ask HN episode review · December 15, 2026

**Detached candidate for D1, D2 and L1.** No new show or episode row has
maintainer approval. The [December 14 approval](../2026-12-14/Review.md)
and [Release checksums](../../CatalogRelease.sha256) still apply to the
existing resources. This directory stays outside the app targets.

## One capture for both reviews

The private archive for the approved revision was unavailable. The
[original pin](../2026-12-14/revision.json) identifies 231,230 bytes with
SHA-256 `b64b5aaaadd8b2df713934d7b0ba89e4f317c4211b2d7f2be5d282643e5b8c09`.
A separate [capture](capture.json) of the
[Algolia tree](https://hn.algolia.com/api/v1/items/50876124) on December 15 UTC
yielded 261,326 bytes with SHA-256
`756522f014028330a24463b91d510e9f9651fc2d809f3aa2c325350750884a05`.
Both ledgers use that exact input. Offsets count Unicode code points from
zero through the character before `end` in HTML-unescaped text including markup.

The [coverage table](coverage.csv) follows the validated tree in preorder,
including [the root](https://news.ycombinator.com/item?id=50876124) and
517 replies down to depth seven. Of 518 positions, 455 were retained and
63 added. The capture report lists each addition. None were missing,
deleted, dead, unattributed or unavailable. All retained parent IDs,
sibling positions, states and creation times agreed with the
[previous seed](../2026-12-14/seed.json). Contributor counts rose from
357 to 401. Grouping within the retained posts agreed, but 426 contributor
numbers changed with traversal order. These numbers are revision-local.

The prior seed cannot establish unchanged wording. I checked each prior
span in the new text with its surrounding item and reply context. I
rechecked titles, aliases, public links, parent requirements and stance,
then compared the grouped result with all 518 earlier show links. No
previously supported span required a different offset, target or stance.
The six [withdrawn shows](../2026-12-14/Review.md#withdrawals) stay outside
the catalog. There were no withdrawals due to missing source positions.

The [show review](review.csv) retains 546 supported and 60 held spans from
the earlier inventory. The 14 old episode markers remain held on the show
side. Six previously unclassified replies now supply direct show context
for nested replies. The new positions add 28 supported and 37 held spans.
The result is 580 candidates and 97 exclusions across 355 positions. All
318 original active show mappings still resolve. In a hypothetical preview,
551 post/show pairs across 312 positions would include 273 positive, 98
neutral, 34 critical and 146 unclear. Only independent show assessments
supply those stances. Episode approval cannot change them.

## First pass over the 14 flags

The first 14 rows of the [episode ledger](episode-review.csv) correspond
to the held spans in the [previous review](../2026-12-14/review.csv).
There are ten distinct items. Six spans identify a listing, one suggests
a source-only match and seven identify series. The
[publisher’s series index](https://www.dancarlin.com/Hardcore-History-Series/)
distinguishes collections and installments.

| HN item | Start | Finding |
| --- | ---: | --- |
| [50876629](https://news.ycombinator.com/item?id=50876629) | 73 | Parent 50876551 and the Ford role establish [interview 151](https://fs.blog/knowledge-project-podcast/alan-mulally/). |
| 50876656 | 38 | WWI collection, episodes 50–55. |
| [50877348](https://news.ycombinator.com/item?id=50877348) | 57 | [Visa](https://www.acquired.fm/episodes/visa) matches Acquired season 13 episode 4, outside the ordinary starter selection. |
| 50877348 | 136 | The parent identifies Hardcore History. The reply narrows the Mongol arc to 43–47. |
| 50880168 | 260 | WWI aviation and episode 10 agree. |
| 50880627 | 0 | The full Mongol arc again, with no individual part. |
| 50882350 | 528 | Duckworth’s interview with Grant is already in the starter. |
| [50882726](https://news.ycombinator.com/item?id=50882726) | 0 | The paid Mongol collection, 43–47. |
| 50882726 | 114 | The WWI collection, 50–55. |
| 50882726 | 289 | The opening of the Roman Republic series, 34–39, without an identified recording. |
| 50882726 | 352 | The Pacific war series, 62–67. All six appear in RSS. No installment was selected. |
| 50884491 | 39 | [Transcript 6](https://darknetdiaries.com/transcript/6/) resolves the Beirut story. |
| 50888370 | 231 | A possible connection to [Hardcore History 61](https://www.dancarlin.com/product/hardcore-history-61-blitz-painfotainment/). The archive is paid. |
| 50888662 | 33 | The sitcom profile on [Acquired](https://www.acquired.fm/episodes/seinfeld) overlaps the starter. |

## Whole-thread pass

I reviewed the root, all replies and the links in context for individual
names, numbers, guests, dates and topics. The position table distinguishes
269 items with only show review, 136 without an episode clue, 54 with only
held leads, 50 with matches and nine with both. Its span and row counts
can be reconciled against the two ledgers by item ID. A lead is a distinct
item and span. Several target rows may share it.

- **165 leads in 113 positions.** Of these, 90 support 105 candidate rows.
  The 75 remaining leads have individual exclusion reasons. The ledger
  identifies 36 series, 19 unsupported clues, eight ambiguous shows, eight
  outside-catalog references, two withdrawn sources, one roundup and one
  recurring segment. A held row may record a parent that lacks a usable
  show link. It contributes no evidence.
- **101 proposed post/target associations.** Repeated evidence in 50880168,
  50884491 and 50886120 collapses to the earliest span per target. Three
  targets each have two posts, including the CoRecursive discussion in
  50888460 and its reply 50889024.
- **98 distinct targets in 39 shows.** The 92 listed IDs overlap 12 ordinary
  entries. Adding the other 80 would bring the starter from 897 to 977
  listings. Six targets are source-only. Actual release associations
  remain zero for this revision.

| Unit | Confirmed, listed | Confirmed, unavailable | Possible, listed | Possible, unavailable |
| --- | ---: | ---: | ---: | ---: |
| Candidate rows | 57 | 3 | 42 | 3 |
| Post/target pairs | 53 | 3 | 42 | 3 |
| Distinct targets | 50 | 3 | 42 | 3 |

[50881146](https://news.ycombinator.com/item?id=50881146) names a
[Billy Corgan interview on Popcast](https://podcasts.apple.com/us/podcast/id120315823?i=1000797683162).
The publisher identifies episode 587 on October 23. Neither entry in the
catalog feed supplies it. The show stance remains neutral. The other
interview mentioned there has no catalog show.

[50882194](https://news.ycombinator.com/item?id=50882194) uses parent
50879611 to identify Search Engine. Its own neutral show reference
supports the nested faith question, which has both an original and a replay.
The same caution applies to both Berghain parts in 50884907. In 50884466
the guest recommends a [Shift Key episode](https://podcasts.apple.com/us/podcast/id1728932037?i=1000802445665)
during an unidentified Volts program. The parent names both shows.

Fifteen added positions contain leads. Five supply candidate matches,
including the prediction-market reply 50889666. Both shows in the parent
of 50897006 released on December 14. The
[earlier program’s publisher](https://www.backendbanter.fm/) points listeners
to Technically Qualified, which fits the subject. The association remains
possible. The two links in 50890314 belong to a different show outside the
catalog. The unlinked parent in 50901953 cannot support a bank story.

## Evidence and distribution

[ADR-0031](../../../Docs/adr/0031-reviewed-episode-evidence.md) governs the
ledger. A candidate key distinguishes alternatives within a span. Only the
full episode ID or a reviewed source-only publisher page identifies a target.
A required direct parent must itself have a valid show link. Each possible
association has a display explanation separate from its internal reason.

I checked 53 catalog feeds over HTTPS on December 15 UTC, including
alternative shows and exclusions. I compared the captured XML digests and
parsed the records with the production [FeedClient](../../../BetterPodcasts/Services/FeedClient.swift)
and [starter extractor](../../../scripts/starter/main.swift). A listed ID
comes from its show and publisher GUID, falling back to the parsed audio
URL. I checked that the ordinary overlaps have identical listing facts and
that each additional route passes the [starter checks](../../../scripts/starter-catalog)
and editorial exclusions. Labels are independently written. No audio was
fetched and playback was not tested.

The [frozen facts](episode-facts.jsonl) contain one record per candidate
target under [ADR-0032](../../../Docs/adr/0032-mentioned-episode-listings.md).
The SHA-256 in each fact identifies the captured XML for its catalog feed.
Public episode links come from publisher pages or show-specific Apple
records, with episode identity checked separately. All 98 references
returned HTTP 200, including a successful retry for 50886000. No publisher
page remained inaccessible. A successful request alone cannot prove identity.

The [six source page hashes](source-pages.csv) identify the decoded HTTP
bodies used for the unavailable targets. Four recordings are absent from
the catalog feeds, including both interviews on The Ezra Klein Show.
The other two, at 50878456 and 50892325, fail the public enclosure check.
Their facts omit the URL, ID and duration. No title, summary, transcript,
author identity, comment text or private capture is included as source data.

## Reuse without another capture

Keep the exact private archive in an owner-only directory outside the
repository. Transfer it privately if needed. Set `ARCHIVE` to the local
file and use the [input pins](revision.json) from this directory. From the
repository root, verify the bytes before a detached build.

```sh
REV=Data/Discussion/2026-12-15
python3 -B - "$ARCHIVE" "$REV" <<'PY'
from hashlib import sha256
import json
from pathlib import Path
import sys

archive, rev = map(Path, sys.argv[1:])
pins = json.loads((rev / "revision.json").read_bytes())
for name, path in [
    ("source", archive),
    ("catalog", Path("BetterPodcasts/Resources/Catalog.json")),
    ("review", rev / "review.csv"),
    ("episodeReview", rev / "episode-review.csv"),
    ("episodeFacts", rev / "episode-facts.jsonl"),
    ("frozen", Path("StarterCatalog/Frozen.jsonl")),
]:
    if sha256(path.read_bytes()).hexdigest() != pins[name + "SHA256"]:
        raise SystemExit(f"{name} mismatch")
PY
```

If a digest differs, stop. A fresh request can produce different bytes
even for the same number of posts. A new capture requires a separate
revision and review. Reuse the frozen extracts offline for both builds
and compare all output bytes. A hypothetical preview may include the
candidate rows solely to prepare a detached review packet. Preserve the
input ledgers. Obtain fresh maintainer approval for the exact resources
and manifests before updating any distribution status or release pin.
