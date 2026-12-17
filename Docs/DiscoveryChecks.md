# Offline discovery checks

[2E · #12](https://github.com/johnymontana/better-podcasts/issues/12) protects
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) and
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea). On each pull request
the [snapshot job](../.github/workflows/discussion.yml) regenerates the discussion
fixture offline. [CI](../.github/workflows/ci.yml) runs the production scheme and
requires both graph tests, the UI journey and all 40 timing samples.

## Repeat locally

Start at the measured revision with the [CI tools](CI.md#run-locally) and resolved
packages. Set `device` to an installed simulator. Repeat with a fresh output path
on iPad Pro 11-inch (M5). Require two hosted passes and one UI pass with no skips.

```sh
set -e
python3 -B scripts/discussion/test_snapshot.py -v
device="iPhone 17 Pro"
out=$(mktemp -d)
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination "platform=iOS Simulator,name=$device,OS=26.5" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -only-testing:RelatedPodcastsTests/DiscoveryRegressionTests \
  -only-testing:RelatedPodcastsUITests/DiscoveryJourneyTests \
  -resultBundlePath "$out/checks.xcresult" test
python3 scripts/ci/baselines.py "$out/checks.xcresult" --discovery
```

## Episodes mentioned on HN

Check the [player route](PlayerGuide.md#episodes-mentioned-on-hn) for
[D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog),
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume).
Run from the repository root with the production scheme. Change `device` to
`iPad Pro 11-inch (M5)` and use a new result path for the second run.

```sh
device="iPhone 17 Pro"
out=$(mktemp -d)
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination "platform=iOS Simulator,name=$device,OS=26.5" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -only-testing:RelatedPodcastsUITests/EpisodeMentionJourneyTests \
  -only-testing:RelatedPodcastsUITests/ThreadNavigationTests/testReviewedEpisodeLinksAndUnavailableListing \
  -only-testing:RelatedPodcastsTests/FixtureIsolationTests \
  -resultBundlePath "$out/mentions.xcresult" test
```

### Expected fixture results

The [UI cases](../BetterPodcastsUITests/EpisodeMentionJourneyTests.swift) use
`BP_TEST_MODE=fixtures` and a fresh `BP_TEST_LIBRARY` UUID per case. Reuse it only
to relaunch. With `BP_TEST_DISCUSSION=episodes`, the [synthetic review](../BetterPodcasts/Fixtures/FixtureEpisodeDiscussion.json)
starts in Offline mode. Use `BP_TEST_FORBID_REQUESTS=1` for the strict journey.
Any attempted dispatch fails the run.

- **Discover → Episodes mentioned on HN** shows four confirmed rows, then
  one possible row. Atlas and Port each have a separate **Lights at the harbor**.
  The two Atlas sources share one listing. Item 2 confirms it and **First trip of
  the day**. Reply 3 needs that parent. It marks both the Atlas listing and
  **Night crossing** as possible, with “The guest appeared twice.” Check the
  reason on the row and the source card. The single link on Night crossing
  opens the reply. Use Back to return to details.
- Port’s **A vanished film** says **Listing unavailable** and opens item 4.
  Only the other listing has playback, download and menu buttons. In Offline
  mode the local thread stays readable and **Open item on Hacker News** is hidden.
- Save Atlas’s **Lights at the harbor** and choose **Play Last**. Use **Play Next**
  for **Night crossing**, then **Play Last** for **First trip of the day**.
  Relaunch and check Up Next for Night crossing, Lights, then First trip.
  Only Lights is saved. No file is downloaded. Try the first item and choose
  **Stay offline**. The order stays intact and History stays empty.
- For the empty case use `BP_TEST_DISCUSSION=pair` with the ordinary fixture
  settings. Select Business and **On this device** in New episodes. Expect
  **No reviewed episode mentions yet**, no group headings and **Back to shows**.
  Both filters remain selected.
- Start with `BP_TEST_DISCUSSION=episodes` and requests forbidden. Relaunch
  with `BP_TEST_DISCUSSION=withdrawal` and `BP_TEST_DISCUSSION_READ=fail-once`. Open **Night crossing** and tap
  **Try again**. Expect **Episode unavailable** without any episode actions.
  Repeat with the episode queued before relaunch. Check for **Show only**
  and **Remove from Queue**. In another fresh library retry on Atlas after
  searching for **Night**. The query stays, the match disappears, Discover
  shows the updated date label and **Add episodes** has no Night match.
- For the update case omit the strict guard and set `BP_TEST_FEED=normal`.
  Open Atlas’s Lights, turn off Offline mode and tap Atlas. The
  [local feed](../BetterPodcasts/Fixtures/FixtureAtlas.xml) replaces the title
  with **Same publisher title**. Night crossing becomes **Evening ferry** and
  remains possible. Relaunch with `BP_TEST_DISCUSSION=withdrawal` and
  `BP_TEST_DISCUSSION_READ=fail-once`. The failed first read preserves the old
  review. Tap **Try again** from item 2. The [replacement](../BetterPodcasts/Fixtures/FixtureWithdrawalDiscussion.json)
  deletes that comment and removes both links in reply 3. Go back to the
  open episode. **Show only** still holds after a second refresh. The
  collection now has just the two Port entries and no possible group.

### Upgrade and withdrawal

Run these ten cases against temporary stores. The [starter tests](../BetterPodcastsTests/EpisodeRepositoryTests.swift)
interrupt joint publication, reopen and retry. The [discussion tests](../BetterPodcastsTests/DiscussionRepositoryTests.swift)
cover mismatches, exact identity, parent evidence and withdrawn legacy references.
The [feed tests](../BetterPodcastsTests/FeedRefreshTests.swift) protect current
listings across a short feed and listener edits across corrections.

```sh
device="iPhone 17 Pro"
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination "platform=iOS Simulator,name=$device,OS=26.5" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -only-testing:RelatedPodcastsTests/EpisodeRepositoryTests/testJointUpgradeResumesAfterStarterAndReusesPublishedListings \
  -only-testing:RelatedPodcastsTests/DiscussionRepositoryTests/testDiscussionOnlyWithdrawalInvalidatesLocalPagesAndPendingSelections \
  -only-testing:RelatedPodcastsTests/DiscussionRepositoryTests/testReviewedSourcesNeedExactShowAndCurrentParent \
  -only-testing:RelatedPodcastsTests/DiscussionRepositoryTests/testWrongDigestsAndCrossShowReviewLeaveThePublishedPairAvailable \
  -only-testing:RelatedPodcastsTests/DiscussionRepositoryTests/testRejectMixedAndUnknownSeedVersions \
  -only-testing:RelatedPodcastsTests/DiscussionRepositoryTests/testPendingReferenceResolvesOnPublisherChangeThenDisappears \
  -only-testing:RelatedPodcastsTests/DiscussionRepositoryTests/testWithdrawnPendingReferenceCannotReappearOnPublisherChange \
  -only-testing:RelatedPodcastsTests/FeedRefreshTests/testReviewedListingsSurviveShortFeedThenLoseOnlyReviewRetention \
  -only-testing:RelatedPodcastsTests/FeedRefreshTests/testLateDownloadAndProgressRaceCorrectionAndSurviveReopen \
  -only-testing:RelatedPodcastsTests/FeedRefreshTests/testOlderResponseCannotReplaceNewerListing \
  test
```

### Simulator comparison

Use the [production matrix](Journeys.md#discovery) for the current build.
The [collection and reply](PlayerGuide.md#episodes-mentioned-on-hn),
[withdrawn listing](Screenshots/WithdrawnEpisode.png) and [queue](Screenshots/MentionQueue.png)
use the isolated Atlas and Port fixture. The earlier runs below predate the
Home and sidebar changes.

December 16, 2026 · Xcode 27.3 (27C47) · iOS Simulator 26.5.
The production retry tests for D1, D2 and L1 passed on iPhone 17 Pro
and iPad Pro 11-inch (M5) with requests forbidden. The unavailable screen
appears after withdrawing the synthetic Atlas episode on iPhone at Accessibility
Large. Back remains available and the episode menu disappears. With the
episode queued, **Show only** replaces **Possible match** and **Remove from
Queue** stays available. Both simulators ran in dark appearance with Reduce
Motion. XCTest checked labels. Spoken VoiceOver and physical devices remain unverified.

December 15, 2026 · Xcode 27.2 (27B52) · iOS Simulator 26.5 (23F77).
Both iPhone 17 Pro and iPad Pro 11-inch (M5) passed five UI and eight
isolation cases each. The nine upgrade cases passed on iPhone 17 Pro.
The [strict flight journey and negative control](FlightTest.md#pull-request-smoke-test)
both passed on iPhone 17 Pro Max. All runs used the production scheme with
local fixtures and had zero skips. No request path was added.

Compare the [Postcard scheme](../DesignSpike/RelatedPodcastsDesign.xcodeproj)
in both device families with [Discover](../DesignSpike/Previews/discover.png),
[Episode](../DesignSpike/Previews/episode.png), [Thread](../DesignSpike/Previews/thread.png)
and [Library](../DesignSpike/Previews/library.png). Start with
`-preview discover`, then use `-preview episode`, `-preview thread` and `-preview library`.

- **D1.** The earlier production layouts kept the coastal header and show shelf.
  A single row leads to the collection above New episodes. The fixture uses
  initials for artwork. On iPhone, scroll to see all the possible matches.
  At standard size the iPad fits both groups on one screen.
- **D2.** The earlier source card and reply used serif headings and teal accents. Production uses contributor
  numbers, item IDs and the text-unavailable message in place of the mock’s
  names and paraphrases. At Accessibility Large the controls stack below the
  listings. The explanation wraps on the phone. In dark appearance the iPad
  shows both source labels and their item numbers together.
- **L1.** The restored queue showed the three
  synthetic Atlas listings and a single bookmark on an iPhone simulator.
  With no local audio, details show **Offline mode · Audio unavailable**.
  The mock opens with a mini player. Here it stays hidden throughout.
- XCTest checked the accessibility labels for certainty, the reason,
  **Listing only**, **Listing unavailable** and source item numbers. With
  Reduce Motion enabled on both simulators (verified via UIKit), the
  Accessibility Large case passed again from Discover to the reply.

The fixture guard measures dispatch attempts. Use the [physical run sheet](FlightTest.md#physical-run-sheet)
for actual traffic, transfers, audible playback, interruptions and lock-screen
controls. Spoken VoiceOver order, motion and hardware accessibility remain
open under [#18](https://github.com/johnymontana/better-podcasts/issues/18).

## Review the evidence

The [nine positions](../scripts/discussion/fixture/tree.json) and
[review decisions](../scripts/discussion/fixture/review.csv) are synthetic.
Keep them out of release data. Check the [generated bytes](../Data/Discussion/README.md#rebuild-without-networking)
and [graph assertions](../BetterPodcastsTests/DiscoveryRegressionTests.swift)
against the following independent expectations before updating any golden file.

- Item 50876124 is the original post. Contributor 1 recommends Acquired and
  Hardcore History at 50876509. Contributor 2 supports both at 50877348, where
  “HH” needs its parent. Item 12 is neutral on Acquired and critical of Hardcore
  History. Item 16 has no approved alias. The Vergecast stays unlinked. Require
  seven mentions. For Acquired, Hardcore History ranks first with two supporters,
  then 99% Invisible with one from 50876597.
- Check the [episode evidence](../scripts/discussion/fixture/references.json)
  independently against the [RSS](../BetterPodcasts/Fixtures/FixtureRSS.xml)
  and [Atom](../BetterPodcasts/Fixtures/FixtureAtom.xml) IDs. Only 50876509 →
  Morning ferry and 50876597 → Crossing the bay qualify. The question about Visa
  at 50877348 cannot link even to a real listing for the same show.
- After [withdrawal](../scripts/discussion/fixture/withdrawn.json), 50876509 has
  no author or excerpt. Its replies remain, with four surviving mentions.
  Expect zero shared recommendations, no ferry comment or episode reference
  and one surviving Crossing reference. Both listings remain. Check after two
  imports, checkpoint and reopen before reimport.
- Negative control exercised on December 14. Changing item 12 from critical to
  positive and recomputing `reviewSHA256` in `revision.json` failed
  `SnapshotTests.test_reviewed_aliases` on the stance. Restoring both inputs
  passed all eight snapshot tests.

## Large text and relaunch

Compare [Search](../DesignSpike/Previews/search.png) and the
[thread](../DesignSpike/Previews/thread.png) in [Postcard](../DesignSpike/README.md).
With answers off, follow **Why do people like Acquired? → Read the post and reply**.
The [production test](../BetterPodcastsUITests/DiscoveryJourneyTests.swift) uses the
keyword **Acquired**. This build has no answer model or question suggestions.

Launch with a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures`,
`BP_TEST_FEED=offline` and `BP_TEST_DISCUSSION=pair`. Turn on Offline mode and
wait for network activity to pause. In Search open the discussion match for
Acquired, check the positive mention in item 11, read reply 12 and open Hardcore
History. Follow its two-person recommendation back to Acquired. Terminate and
repeat using the same UUID. Offline mode must still be on.

Both simulator runs below passed the journey twice at Accessibility Large.
In the XCTest attachments, the source card and indented reply wrap on phone.
The tablet fits the show, source and discussion match together. Check the serif
headings, readable contributor numbers, positive labels and working Back controls.
The fixture uses plain artwork. No personal library, raw HN text or live feeds
are needed.

## Measured keyword search

The current Debug timing test uses 318 catalog shows and the
[977-listing starter catalog](../StarterCatalog/StarterManifest.json).
The [discussion snapshot](../Data/Discussion/2026-12-15/manifest.json)
has 518 positions, 551 approved show mentions and 101 episode associations
without excerpts. CI records this pair as `starter-2026-12-15-977` and
`discussion-2026-12-15-518-551-101-v4`.

### Before the catalog review

December 14, 2026 · BetterPodcasts Debug 1.0 (1) ·
`10d1bb825d50c34d40309f2dfe6468918224f5bb` · Xcode 27.2 (27B52) · iOS
Simulator 26.5 (23F77). Three passes per simulator, zero failures or skips.
The [published tree](https://github.com/johnymontana/better-podcasts/tree/c5483b2ffbec91d68209a4f527c68987a4ad96cc)
matches that local revision. Both runs used the original 324 shows, 916
listings and 455 discussion positions with zero approved excerpts. These measurements predate the [catalog approval](../Data/Discussion/2026-12-14/Review.md).

| Simulator | Cold n | Cold p95 ms | Cold variance ms² | Warm n | Warm p95 ms | Warm variance ms² |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| iPhone 17 Pro | 20 | 13.498 | 24.808 | 20 | 11.114 | 25.011 |
| iPad Pro 11-inch (M5) | 20 | 14.903 | 30.580 | 20 | 11.635 | 27.211 |

Alternate **Acquired** and **Episode from** ten times each. Cold is the first
query after reopening the indexed store. Warm repeats it immediately. The
[baseline harness](../Shared/LaunchTimings.swift) records microseconds for the
repository call through the decoded first page. OS caches can remain warm.
Import, reopening, UI debounce and rendering are outside the timer. The
[exporter](../scripts/ci/baselines.py) reports milliseconds, nearest-rank p95
and sample variance with divisor n − 1 across each query mix.

## Hardware checks for #18

The [proposed warm p95 target of 200 ms](OfflineDiscovery.md) applies to the oldest
test iPhone. Simulator measurements cannot establish that result. The
[#18 device tester](https://github.com/johnymontana/better-podcasts/issues/18)
should record the [run sheet](Baselines.md#hardware-run-sheet-for-18), query mix,
sample counts, p95, variance and redacted evidence for each run.

- **Pending on the oldest iPhone.** Repeat both selectors on a signed test build
  with the device destination, models unavailable, Airplane Mode on and Wi-Fi off.
  Time first visible results separately. Report any miss with the build, corpus,
  thermal state and matching previous revision.
- **Pending on iPhone and iPad.** With VoiceOver, large text, dark appearance and
  Reduce Motion, repeat the journey after relaunch. Check focus order, spoken
  snippets, parent and reply navigation, endorsement labels, supporter count and
  Back. On iPad check portrait, landscape and a narrow window. Repeat with the
  [approved catalog](../Data/Discussion/2026-12-15/Review.md). Confirm two
  contributors for Acquired and Hardcore History. The shipped thread has
  no comment text. Check snippets separately with the excerpt fixtures.
