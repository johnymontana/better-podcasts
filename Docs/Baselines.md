# Launch, migration and playback baselines

[1G · #7](https://github.com/johnymontana/better-podcasts/issues/7) protects
[D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) on the RelatedPodcasts target.
From [Home](../DesignSpike/Previews/first-run.png) open Acquired, play the first local
episode, tap the mini player and pause in [Now Playing](../DesignSpike/Previews/player.png).
Use the first tappable show as the [two-second target](OfflineDiscovery.md) and a changing
playback clock as the continuity check. The [Postcard mock](../DesignSpike/README.md)
supplies the interaction reference only.

## Repeat the simulator smoke tests

Use the [CI toolchain](CI.md#run-locally). This example exercises both test selectors.
A fresh output directory keeps bundles separate. Use a clean checkout at the measured
commit and export the summary before changing revision or Xcode.

```sh
out=$(mktemp -d)
bash scripts/ci/test.sh RelatedPodcasts "$out" baseline "iPhone 17"
python3 scripts/ci/baselines.py "$out/RelatedPodcasts.xcresult" > "$out/after.json"
```

For the pre-rename control, run the same lane at `6b3248d` on the same
simulator before the current build. Use a separate output directory, scheme
`BetterPodcasts`, bundle `BetterPodcasts.xcresult` and output `before.json`.
Run each exporter **in its own checkout**. It reads the revision from Git
and names that checkout’s Debug product. Keep other work off the measured
simulator and unset `TEST_RUNNER_BP_RANKING_MATRIX` for both runs.

The [scheduled job](../.github/workflows/baselines.yml) runs this weekly and on manual
dispatch with iPhone 17 and iPad Pro 11-inch (M5), iOS 26.5, Xcode 26.6 on macOS 26.
The normal PR scheme also runs these tests. To substitute an installed simulator,
use the [production command](../AGENTS.md#build-and-verify) with both
`-only-testing:RelatedPodcastsTests/LaunchBaselineTests` and
`-only-testing:RelatedPodcastsUITests/LaunchBaselineUITests`. Expect three hosted
and one UI test, zero failures and no skips. The [exporter](../scripts/ci/baselines.py)
requires every expected sample. Scheduled artifacts retain only a JSON summary for
30 days. It contains the commit, toolchain, simulator model and OS, corpus names,
timing samples and stall count. Keep logs, result bundles, device IDs, traces and
any listener or publisher content out of reports.

### Fixtures and measurements

Both version 2 workloads use the 318 active shows with six additional
`baseline-only-` IDs in the Debug fixture. All 324 use local test URLs.
The six stand-ins preserve the benchmark size after the
[catalog review](../Data/Discussion/README.md). They never enter the production catalog.

- **empty-v2** opens a new Relate file with the 324-show fixture and no episodes or
  listening state. Time open through catalog and library load, then checkpoint and
  repeat after releasing the store.
- **legacy-v0** uses [LegacyLibraryFixture](../BetterPodcasts/Fixtures/BaselineFixture.swift).
  Time the same open including schema migration. Check the retired follow, saved state,
  23.125-second position, player, playlist and queue order. Import the full seed,
  browse Discover and Acquired locally, checkpoint and reopen. Repeat the checks.
- **full-v2-324x3** uses [BaselineFixture](../BetterPodcasts/Fixtures/BaselineFixture.swift).
  Each fixture show has three synthetic dated
  entries using the same 30-second silent clip. The [hosted tests](../BetterPodcastsTests/LaunchBaselineTests.swift)
  start muted AVPlayer playback before measuring the 972-entry import, including
  publication and checkpoint. Refresh Acquired with local XML to add one entry.
  Compare media progress with monotonic wall time over import and refresh. Fail on
  stalled notifications, no progress, a stopped player or at least 500 ms of lost
  progress. Shorter glitches can escape this smoke check. Verify the bookmark and
  queue before saving progress. Time a separate checkpoint and reopen, checking
  all 973 links, the fresh listing and exact state.
- The [UI test](../BetterPodcastsUITests/LaunchBaselineUITests.swift) launches Debug
  with `BP_TEST_MODE=baseline`, `BP_TEST_FEED=offline` and a new `BP_TEST_LIBRARY` UUID.
  **Fresh** starts with no store and measures to the hittable Acquired tile. Wait for
  publication separately. **Cold** terminates the process, keeping the 972-entry
  library. **Warm** visits the system Home Screen and reactivates the background
  process. For each of three pairs, start the clock immediately before launch
  or activation and stop after the same tile is hittable. Follow the player route
  after the final pair. These upper bounds include XCTest startup, idle waits
  and accessibility queries.
  OS caches may be warm. Keep first unlock and reboot results separate.

## Measured simulator runs

December 14, 2026 · BetterPodcasts Debug 1.0 (1) · `b4b3e07c93b4d6cb8a2b1a85714ccaa24f10713d`
· Xcode 27.2 (27B52) · iOS Simulator 26.5 (23F77). Local runs of the two selectors
above, four passes per simulator, no failures or skips. The
[published tree](https://github.com/johnymontana/better-podcasts/tree/c7d252b892d7a6a267c94a5769c760623345e0ee)
matches that local revision. These results used the original 324 shows in
`empty-v1` and `full-v1-324x3` alongside `legacy-v0`. Keep them separate
from version 2 measurements.

| Simulator | Fresh ms | Cold ms, n = 3 | Mean ms | Sample variance ms² | Warm ms, n = 3 |
| --- | ---: | --- | ---: | ---: | --- |
| iPhone 17 Pro | 3038 | 3707, 3632, 3400 | 3579.67 | 25616.33 | 732, 1069, 816 |
| iPad Pro 11-inch (M5) | 3967 | 3682, 4576, 4065 | 4107.67 | 201174.33 | 1017, 1180, 970 |

**All six cold samples exceeded 2,000 ms.** See the later
[version 2 comparison](#discover-launch-comparison) for separate app and
XCTest timings. The #18 release tester owns confirmation on the oldest phone.

Each hosted operation below has one sample per simulator, in milliseconds.
Both playback windows recorded zero stall notifications.

| Simulator | Empty open / reopen | Upgrade open / reopen | Import / refresh | Checkpoint / reopen | Playback window / lag |
| --- | ---: | ---: | ---: | ---: | ---: |
| iPhone 17 Pro | 341 / 16 | 172 / 23 | 850 / 15 | 86 / 21 | 866 / 0 |
| iPad Pro 11-inch (M5) | 452 / 46 | 217 / 38 | 1223 / 25 | 112 / 35 | 1250 / 0 |

### Discover launch comparison

[#59](https://github.com/johnymontana/better-podcasts/issues/59) · December 15, 2026 ·
BetterPodcasts Debug 1.0 (1) · Relate 1.6.0 · Xcode 27.2 (27B52) · iPhone 17
Simulator, iOS 26.5 (23F77), dark appearance and Reduce Motion. The control
repeats the issue revision. The integrated build includes the changes to
launch, library recovery and Up Next. Both used the serial four-test run above, a fresh
temporary library, offline feed and `full-v2-324x3` (972 local entries).
Each passed 4/4 with zero skips or failures. Both dedicated bundles passed
the exporter. No competing simulator tests ran during timing. Host load and
OS cache state can vary.

| Revision | Fresh ms | Cold ms | Cold mean ms | Sample variance ms² | Warm ms |
| --- | ---: | --- | ---: | ---: | --- |
| Before · `8b0fb6b` | 3,455 | 2,907 / 3,076 / 3,242 | 3,075 | 28,057 | 466 / 564 / 763 |
| Integrated · `211fa16` | 2,415 | 2,303 / 2,297 / 2,236 | 2,278.67 | 1,374.33 | 336 / 345 / 347 |

**The cold mean fell 796.33 ms. All three hit checks still exceeded 2,000 ms**
by 303, 297 and 236 ms (mean gap 278.67 ms). Fresh fell 1,040 ms and the
warm mean fell 255 ms. The integrated playback window was 649 ms with no
measured lag or stalls. Hosted empty open, upgrade, import and full reopen
took 389, 145, 634 and 24 ms, respectively.

For each build, cold launch the same published fixture separately under
Instruments App Launch (2,200 ms), Time Profiler (7,200 ms) and
`simctl io recordVideo`. Use 1 ms CPU samples with high-frequency, context
switch, kernel stack and waiting-thread sampling off. Each column below
shows elapsed ms from the indicated origin. Ranges span the first and last
matching samples, including gaps.

| Clock and milestone | Before | Integrated |
| --- | ---: | ---: |
| App Launch from first main-thread scheduling to Swift main | 1,599 | 451 |
| Main thread blocked during dyld launch | 1,399 | 334 |
| App Launch · store open / first Discover submission | Trace ended during app initialization | 580–594 / 830 |
| Time Profiler from first dyld CPU sample to Swift main | 1,253 | 826 |
| Time Profiler · store open / library load | 1,469–1,597 / 1,616–1,633 | 943–961 / 969–975 |
| Time Profiler · Discover body / show tile | 1,732 / 1,837 | 1,046 / 1,051 |
| Time Profiler · first Discover submission / time since main | 2,067 / 814 | 1,209 / 383 |
| Video from recording start to visible Acquired / episode rows | 1,515 / 1,566.67 | 716.67 / 798.33 |
| XCTest · earliest positive cold hit check | 2,907 | 2,236 |

Instruments warned of a missing table input. App Launch had no lifecycle
rows. Use thread states, dyld intervals and sampled stacks. Estimate submission
at the first complete main-thread sample back in `_UIApplicationFlushCATransaction`
after the Discover tile and Core Animation commit. The matched Time Profiler
estimate fell 858 ms, from 67 ms over budget to **791 ms under**. Of that
change, 427 ms preceded Swift main. Sampling gaps and host load limit attribution.
Launch was requested when video recording started, so video includes dispatch
and capture delay. The prior video also had possible host contention.

Subtract adjacent activity start times in `xcresulttool get test-results
activities` for the cold launches. Waiting and queries overlap app work.
Neither their sum nor the gap to an independent trace isolates XCTest cost.

| Mean cold interval in ms | Before | Integrated |
| --- | ---: | ---: |
| Automation setup to start of idle wait | 1,136.33 | 709.33 |
| Idle wait to first accessibility query | 1,254 | 1,169 |
| Queries through `BP_METRIC` | 472.67 | 186.67 |
| Idle wait plus queries | 1,726.67 | 1,355.67 |
| Total XCTest time minus Time Profiler submission | 1,008 | 1,069.67 |

Each positive hit check is an upper bound. A [separate test](FlightTest.md#relaunch-and-local-resume)
tapped the tile at the first positive check and opened Acquired during
preparation. No run identifies the first possible touch exactly.
The [#18 device tester](#hardware-run-sheet-for-18) must verify the target
on signed hardware before a release decision.

### Cold launch after the schema checkpoint fix

[#59](https://github.com/johnymontana/better-podcasts/issues/59) · 1G · D1 and L1 ·
December 16, 2026 · Xcode 27.3 (27C47), iPhone 17 Simulator, iOS 26.5 (23F77),
BetterPodcasts Debug, Relate 1.6.0, dark appearance and Reduce Motion.
The control is `9e445f1`, which includes #70. Both builds used
`full-v2-324x3` with the offline feed and 972 local listings.

**XCTest still exceeds two seconds.** The four serial tests above passed
on both builds with zero skips, stalls or measured playback lag. These
runs used the original hit check without any timing probes in the app.

| XCTest, ms | Fresh | Cold | Cold mean | Sample variance, ms² | Warm |
| --- | ---: | --- | ---: | ---: | --- |
| Control | 2,391 | 2,316 / 2,285 / 2,309 | 2,303.33 | 264.33 | 355 / 368 / 279 |
| Updated | 2,475 | 2,258 / 2,313 / 2,270 | 2,280.33 | 836.33 | 337 / 341 / 339 |

**Where the time went.** In a separate control run, we matched XCTest
activity timestamps to app events on the same clock. At the first
display-link callback with a nonempty Acquired tile, we checked that the
window was key, its scene was active and a hit at the tile center reached
a view inside the window. This estimates readiness. A separate UI test
verified navigation by tapping the tile.

| Cold launch from XCTest, ms | 1 | 2 | 3 |
| --- | ---: | ---: | ---: |
| Start of idle wait | 932 | 949 | 993 |
| Window check | 1,447 | 1,443 | 1,515 |
| First accessibility query | 2,100 | 2,109 | 2,167 |
| Positive hit check | 2,279 | 2,300 | 2,343 |
| Window check to positive hit | 832 | 857 | 828 |

The final 828–857 ms included 652–666 ms before the first query and
176–191 ms for queries. Part of the idle wait overlaps launch, so the
full gap cannot be attributed exclusively to XCTest.

**App Launch trace.** We profiled both builds with the same published library
using Instruments App Launch and Points of Interest. We used temporary fixed-name
signposts, with no listener content. Times start at first main-thread
scheduling. The simulator returned no lifecycle rows. Discover appearance
precedes rendering, and the display link estimates frame delivery.

| App Launch, ms | Control | Updated |
| --- | ---: | ---: |
| App initialization | 717 | 687 |
| Begin / finish `LibraryStore.open` | 919 / 1,035 | 876 / 932 |
| Restored library ready to install | 1,067 | 953 |
| Discover appeared | 1,240 | 1,117 |
| First display link / window check | 1,443 / 1,444 | 1,320 / 1,320 |

**What improved.** Reading the bundled catalog overlaps verified store
open. Discover assigns each show its sorting priority once. Covers start
loading when they enter the shelf’s horizontal viewport. All titles
still contribute to the shelf height. In the
[390-point shelf test](../BetterPodcastsTests/OfflineArtworkTests.swift),
initial artwork requests fell from 15 to 3. Scrolling to the last show
loads its cover. Schema checks, migration and media recovery still finish
before the app accepts listener edits.

To check the trace result, we alternated builds outside XCTest in the order
`ABBA BAAB ABBA` with A as control. We terminated the app between launches
and reused the published library. Times include dispatch, from just before
`simctl launch` through the window check. Other builds were active in the
first comparison. We repeated the sequence after those builds finished.

| Cold launches, ms | Control | Updated |
| --- | --- | --- |
| Busy host | 2,544 / 889 / 1,215 / 1,229 / 955 / 932 | 1,224 / 1,425 / 1,408 / 906 / 1,255 / 864 |
| Repeat | 819 / 843 / 841 / 771 / 775 / 769 | 964 / 798 / 797 / 788 / 773 / 852 |

In the repeat, median time from completed recovery through catalog install
and service setup fell from 7.3 to 1.5 ms. Median time from app initialization
to Discover appearance fell from 258.7 to 248.6 ms. End-to-end medians
were 797.0 and 797.6 ms. All 12 updated samples were under two seconds,
but the trace difference of 124 ms did not repeat consistently.

**Early taps and recovery.** The [cold-tap test](../BetterPodcastsUITests/CachedBrowseTests.swift)
held the next preparation until Follow. At the first positive hit check,
tapping Acquired opened the correct show with the previous snapshot. The
show stayed open and Local episode 1 was tappable after the edit. This passed
on iPhone 17 and iPad Pro 11-inch (M5). The offline shelf retained its
long title, category and follow label at accessibility sizes on both.
On iPhone, [offline relaunch tests](../BetterPodcastsUITests/LibraryJourneyTests.swift)
verified playback position, saved episodes, queue and playlist order, and
download state across three cold and warm cycles per library, including
an upgrade from the legacy schema.

The [#18 hardware check](#hardware-run-sheet-for-18) remains open. Confirm
actual touch latency on the oldest test phone before claiming the release target.

### Home launch comparison

December 16, 2026 · D1, L1 · Debug 1.0 (1) · Relate 1.6.0 · local Xcode
27.3 (27C47) · iPhone 17 Simulator, iOS 26.5 (23F77). Both four-test lanes
and their separate exports passed without skips. The runs used the same
disposable simulator in sequence, with no other tests on it during timing.
Each used a new library and the same version 2 workload. The first show
moved from Discover to Home. The clock stopped when `show.1050462261`
existed and was hittable. Both tests kept the `*_discover` metric names,
opened Acquired, played a clip and paused in Now Playing.

| Product and revision | Fresh ms | Cold ms | Cold mean ms | Sample variance ms² | Warm ms |
| --- | ---: | --- | ---: | ---: | --- |
| BetterPodcasts · `6b3248d` | 2,974 | 3,362 / 3,213 / 3,311 | 3,295.33 | 5,734.33 | 662 / 568 / 603 |
| RelatedPodcasts · `1adf50a` | 3,585 | 3,072 / 3,066 / 3,130 | 3,089.33 | 1,249.33 | 245 / 238 / 362 |

**All six cold checks exceeded 2,000 ms.** The mean fell 206 ms. The
candidate missed by 1,072, 1,066 and 1,130 ms. Its warm mean fell from
611 to 281.67 ms. Both hosted playback windows recorded zero stalls and
zero measured lag during import and refresh (2,057 and 1,811 ms).

The single fresh check rose 611 ms. XCTest recorded its first query for
the show 2,763 ms after Launch on the control and confirmed the hit by
2,974 ms. The candidate checked earlier at 2,278 ms, missed, then retried
at 3,451 ms. The gap between queries leaves the actual ready time unknown.
For cold launches the mean from Launch to the first query moved from
2,788 to 2,771 ms, and the mean from that query to the metric fell from
507 to 319 ms. These intervals include automation and waiting for idle.
Host load and caches can affect both runs.

[Home](../BetterPodcasts/Views/HomeView.swift) renders its shelf without
a recommendation query. Only after the fresh metric did XCTest open
[Discover](../BetterPodcasts/Views/BrowseView.swift) and wait for the
dated snapshot. Its [optional pair](../BetterPodcasts/Views/Discussion.swift)
loads in a separate task once a discussion revision exists. Repeat the
first tap and collect an independent physical trace for #18 before
assessing the two-second target.

## Hardware run sheet for #18

[Release gate #18](https://github.com/johnymontana/better-podcasts/issues/18) stays
open pending physical measurements. Record one row per device, configuration,
corpus and condition. Assign a named tester when scheduling. Keep release and
fixture builds separate. Apple Intelligence and asset state require hardware.

| Device and OS | Conditions | Owner | Result |
| --- | --- | --- | --- |
| Oldest supported test iPhone, iOS 17 | Apple Intelligence unavailable, no model | #18 device tester | Pending, unverified |
| Eligible iPhone, iOS 26+ | Feature off, assets absent | #18 device tester | Pending, unverified |
| Same eligible iPhone and OS | Feature on, assets installed | #18 device tester | Pending, unverified |
| Current iPhone, iOS 27 | Record asset state and repeat without a transcription locale | #18 device tester | Pending, unverified |
| iPad, record model and iPadOS | Portrait and landscape, large text and split layout where supported | #18 device tester | Pending, unverified |

```csv
date,owner,model,os_build,assets,app_build,revision,corpus,condition,first_unlock_ms,fresh_ms,cold_ms_1_2_3,warm_ms_1_2_3,cold_mean_ms,cold_sample_variance_ms2,import_ms,refresh_ms,checkpoint_ms,reopen_ms,peak_RSS_MiB,energy_value_unit_window,stalls_count_ms,result,redacted_evidence,follow_up_owner_issue
```

1. Run both selectors on a dedicated signed test install with the same revision,
   configuration and fixtures. Capture the numeric activities. For an uninstrumented
   release candidate, repeat the route with a clean install and an upgrade of an
   isolated previous build. Record actual catalog and seed revisions and counts.
   Verify the [approved catalog](../Data/Discussion/2026-12-15/Review.md)
   and its 977 starter listings (897 ordinary and 80 additional listings)
   on a fresh Release install before refreshing any feeds.
2. Reboot, unlock once, enter Airplane Mode and measure the first launch separately.
   Verify the saved state and cached listing. Repeat the three cold and warm pairs.
   Use a screen recording or Instruments App Launch to time launch through a
   tappable show on Home outside XCTest. Verify a real tap opens the show.
   Record any warm-up separately and calculate sample variance with divisor n − 1.
3. Repeat separately with Instruments. Capture peak resident memory for the app
   process in Activity Monitor during launch, import, refresh and playback. Use
   Energy Log or Power Profiler over equal 60-second windows for idle, playback
   alone and playback with import and refresh. Repeat the clip for the full window.
   Record tool, units, thermal and charging state, battery level and brightness.
   Compare the same model, route and OS. Record audible gaps and their duration
   using approved local audio on the candidate.
4. Background and lock during import and playback. Interrupt and resume, then
   relaunch disconnected. Check Up Next, progress, saved entries and local files.
   Repeat under Low Power Mode, low free space and weak connectivity, recording
   the conditions. Verify retry after restoring storage or connectivity. Complete
   the [transfer checks](MediaDownloads.md#physical-release-check) and the connected
   strict-mode test in #18. Verify VoiceOver labels, larger text, dark appearance
   and Reduce Motion on phone and tablet.
5. For any miss, compare the previous green revision on identical hardware,
   build type, OS, corpus, asset state and measurement method. Report all samples,
   the threshold, variance, repeat count, redacted evidence and a named owner and
   issue. Route launch or measurement regressions to #7, migration to #3, import
   to #5, refresh to #6 and playback to #15. Recheck the fix and record the
   maintainer's go/no-go in #18. Missing runs remain pending.

### Home, interrupted launch and local resume

**Device evidence remains open under [#18](https://github.com/johnymontana/better-podcasts/issues/18).**
The issue numbers below identify the original work. Measure the first tap on Home. Use the [Home comparison](#home-launch-comparison) for the simulator setup.

On December 15, 2026, no authorized test
hardware was connected and #18 had no matching redacted results. The **#18
device tester** owns each row on the matrix above. Keep the signed Debug
fixture separate from the release candidate and record both revisions.

| Case | Repeat for each applicable device | Record in addition to the CSV |
| --- | --- | --- |
| #59 · D1, L1 | Run the four baselines serially on `full-v2-324x3`, then repeat the same cold starts outside XCTest. Tap Acquired on the first visible shelf. | Time to main, open, first frame, successful tap and destination in ms. Record the first unlock, fresh value, three cold and warm pairs, variance, XCTest gap and each miss over 2,000 ms. |
| #60 · D1, L1, L2 | [Interrupt and reopen](FlightTest.md#launch-and-resume-checks-for-18) each disposable fresh and upgraded library twice per stage. Repeat the three launch pairs. | Stage, free space, bounded code on failure, complete revision, saved state, order and verified files after each restart. |
| #50 · L1, L2 | [Re-prepare Up Next](FlightTest.md#launch-and-resume-checks-for-18), relaunch and resume locally. Include a failed next start and an independent pin. | Two downloads, one of one ready, one pending, elapsed time before and after Play, pin reasons and dispatch counts in each network condition. |

Keep any lost state, unsafe recovery or new strict-mode request open as a
release blocker in #18. The independent [#42 review](Delivery.md#evidence-and-sign-off)
also remains pending.
