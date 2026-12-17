# December 15 episode catalog proposal

**Awaiting maintainer review.** The proposal would add **80 listings** and
connect **98 episodes** to **59 HN items**. The [December 14 capture and
approval](../2026-12-14/Review.md) still govern the app. All five
[release checksums](../../CatalogRelease.sha256) passed. Neither the
[show ledger](review.csv) nor the [episode ledger](episode-review.csv)
has any approved rows for this new capture.

## What listeners could trace

For D1, D2 and L1, [item 50877348](https://news.ycombinator.com/item?id=50877348)
identifies [Acquired’s Visa episode](https://www.acquired.fm/episodes/visa).
Its FeedClient ID is
`38dfc25e9a08dccf6566c807276580c9519a7a11d9422b5855cb189ce27ff3f3`.
The proposed starter adds it so it can be saved and queued before refresh.
The Mongol series in that reply identifies no individual recording.

The [review](Review.md) covers the story and 517 replies, including 63
additions and all 14 prior flags across ten items. Every position matched
[coverage](coverage.csv) in order, parent, state and span counts. All 318
catalog sources resolved. The 580 proposed show spans yield 551 links on
312 items, with 97 spans excluded. Only the 273 positive show links count
toward recommendations. Episode links add no votes.

Of 165 episode clues across 113 items, 90 yield 105 candidate rows. Taking
the earliest span per post and target leaves 101 associations. All 38
associations relying on a parent have the required show link across 21
replies. Three episodes have two sources each.

| Certainty | Listed associations | Source-only associations | Distinct listed IDs | Already in starter | Added |
| --- | ---: | ---: | ---: | ---: | ---: |
| Confirmed | 53 | 3 | 50 | 5 | 45 |
| Possible | 42 | 3 | 42 | 7 | 35 |
| Total | 95 | 6 | 92 | 12 | 80 |

- The 75 held clues comprise 36 series, 19 unsupported clues, eight
  ambiguous shows, eight outside the catalog, two withdrawals, one roundup
  and one recurring segment. The ledgers keep the individual reasons.
- Six [source-only targets](source-pages.csv) have no enclosure, ID or
  duration in the proposal. Four are absent from their feeds. Two fail
  public URL checks. No placeholder enters the starter.
- The production [parser](../../../BetterPodcasts/Services/FeedClient.swift)
  processed 53 captured feeds offline. All 98 [facts](episode-facts.jsonl)
  across 39 shows matched the catalog feed and XML hash. All 92 eligible
  IDs matched the parsed show, public route, date and duration. The starter
  preserves all 897 ordinary IDs in order, changing only the 12 overlapping
  labels, then appends 80 IDs in sorted order. All 977 IDs are unique and
  all routes pass the [public URL checks](../../../scripts/starter/catalog.py).
  The starter uses **335,348 of 524,288 bytes**, leaving 188,940 bytes.

## Proposed files for separate approval

These SHA-256 values include final newlines. They assume all 580 show and
105 episode candidates pass individual review, with all holds intact.
The proposal covers independent labels, uncertainty explanations, public
episode references and listing metadata. It excludes comment text, usernames,
publisher prose, images, transcripts and audio. Playback was not tested.

| Intended path | Bytes | Proposed SHA-256 |
| --- | ---: | --- |
| `BetterPodcasts/Resources/Catalog.json` (unchanged) | 123,731 | `91c046eddd117ab9ca487cece2fe34299e96ca11cfd7991b27ffc59f0dad10ed` |
| `StarterCatalog/StarterCatalog.json` | 335,348 | `b022ef95cc099786414e0fbecd62f100614bb8a9657c0a994037fef8f27e6df0` |
| `StarterCatalog/StarterManifest.json` | 90,452 | `2cc3539f5f4d2029cb33b2e25dfb7f223ad5194e9d65479cb8f15c7a2e693d41` |
| `Data/Discussion/2026-12-15/seed.json` | 141,470 | `224725979f5caccc4c3ee6883d22e1fce1ad82a9f376a8cf4c9b087cf1898261` |
| `Data/Discussion/2026-12-15/manifest.json` | 1,584 | `d6887135d817f1af6125a03c59996b06aa18459105fde5e152fe297dd0a280ef` |
| `Data/Discussion/2026-12-15/exceptions.json` (audit only) | 11,706 | `33f57e4594c42711e955ec085565ad0dc29adbac48af006f09e657d524c3c004` |

The [builder](../../../scripts/discussion/build.py) uses parser and generator
version 2. The projected revision is
`98ed5d07149a1f8107fb098123677fe3a6bdb93b78d17704ad2290d467abb9f3`.
The two offline previews were byte-identical across all five generated files.
Only the discussion manifest differs from the projection above. Its 1,854-byte
**preview** includes the input ledger hashes and a warning. Its SHA-256 is
`e1efcb513d774f754a4eeb1db32a747aa8e58850687fbf9490890f0dc6af5309`.
Never approve or distribute the preview.

## Reproduce offline

Use the [pinned inputs](revision.json) and the unchanged catalog above.
Run from the repository root at `fb331ad` with Python 3.10+ and Xcode 26.
Set `ARCHIVE` to the exact private HN file. A different capture requires
a new review even if the number of posts matches.

| Input | SHA-256 |
| --- | --- |
| Private tree, 261,326 bytes | `756522f014028330a24463b91d510e9f9651fc2d809f3aa2c325350750884a05` |
| `review.csv` | `a021bfee8452be0b1f741f6722437df1913861a6501a889d50a5da1e0cdacf3b` |
| `episode-review.csv` | `9421ffe0abe9e080ed6cad90d8e8ea4eac60a30f37497699670c403b2a4988c8` |
| `episode-facts.jsonl` | `70b531fe76338e4eef7f2ab335c768e5bd8f3f9a8b0779b6325d39d6d8fadec8` |
| `StarterCatalog/Frozen.jsonl` | `a630a1eb90f55e9d27ea3258468c7189284f08e3bd430c3409c4210f6a9cc95f` |
| Projected show ledger in memory | `7f1b84695037223f68cea376d53239b53980df6169d1de915e62207ec701fe16` |
| Projected episode ledger in memory | `a3aca2e3f963cc971d14e91c525b8116bb32c0f5b9d15c8f56d82fa8bb4d9c68` |

```sh
set -eu
REV=Data/Discussion/2026-12-15
FROZEN=StarterCatalog/Frozen.jsonl
OUT=$(mktemp -d)
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/preview" --frozen "$FROZEN" --preview
python3 -B scripts/discussion/build.py "$ARCHIVE" "$REV" "$OUT/repeat" --frozen "$FROZEN" --preview
diff -ru "$OUT/preview" "$OUT/repeat"
shasum -a 256 "$OUT"/preview/*
python3 -B scripts/discussion/test_snapshot.py
scripts/starter-catalog verify
shasum -a 256 -c Data/CatalogRelease.sha256
```

To check the proposed digests against the previews, run the ordinary
builder on the same hypothetical ledger bytes **in memory only**. This
writes no approvals, ledgers or release files.

```sh
python3 -B - "$ARCHIVE" "$REV" "$FROZEN" "$OUT/preview" <<'PY'
from hashlib import sha256
import json
from pathlib import Path
import sys
from scripts.discussion.build import CATALOG, build, hypothetical_review

archive, rev, frozen, preview = map(Path, sys.argv[1:])
pins = json.loads((rev / "revision.json").read_bytes())
show, episode = (hypothetical_review((rev / f).read_bytes())
                 for f in ("review.csv", "episode-review.csv"))
pins.update(reviewSHA256=sha256(show).hexdigest(),
            episodeReviewSHA256=sha256(episode).hexdigest())
files = build(archive.read_bytes(), CATALOG.read_bytes(), show, pins, episode,
              (rev / "episode-facts.jsonl").read_bytes(), frozen.read_bytes())
for name, data in files.items():
    if name != "manifest.json":
        assert data == (preview / name).read_bytes()
    print(name, len(data), sha256(data).hexdigest())
PY
```

Before promotion, complete the individual checks, re-freeze the eligible
[parser targets](../../../StarterCatalog/README.md#reviewed-episode-targets)
from the matching private XML and follow the [detached rebuild and approval
procedure](../README.md#detached-rebuild-and-approval) without preview mode.
Compare every resulting file against the proposal. Stop on any mismatch or
changed decision and prepare new digests. A separate maintainer decision
must name the actual files and manifest digest before any release staging
or pin change.
