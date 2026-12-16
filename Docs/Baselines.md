# Launch, migration and playback baselines

[1G · #7](https://github.com/johnymontana/better-podcasts/issues/7) protects
[D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) on the BetterPodcasts target.
From [Discover](../DesignSpike/Previews/home.png) open Acquired, play the first local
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
bash scripts/ci/test.sh BetterPodcasts "$out" baseline "iPhone 17"
python3 scripts/ci/baselines.py "$out/BetterPodcasts.xcresult"
```

The [scheduled job](../.github/workflows/baselines.yml) runs this weekly and on manual
dispatch with iPhone 17 and iPad Pro 11-inch (M5), iOS 26.5, Xcode 26.6 on macOS 26.
The normal PR scheme also runs these tests. To substitute an installed simulator,
use the [production command](../AGENTS.md#build-and-verify) with both
`-only-testing:BetterPodcastsTests/LaunchBaselineTests` and
`-only-testing:BetterPodcastsUITests/LaunchBaselineUITests`. Expect three hosted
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
- **legacy-v0** uses [LegacyLibraryFixture](../BetterPodcastsTests/LibraryStoreTests.swift).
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
  library. **Warm** goes Home and reactivates the background process. Each of three
  pairs starts the clock immediately before launch or activation and stops after
  the same tile is hittable. Follow the player route after the final pair. These
  upper bounds include XCTest startup, idle waits and accessibility queries.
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

**All six cold samples exceeded 2,000 ms.** The #7 performance maintainer owns
the follow-up to separate launch from XCTest overhead with an App Launch trace.
The #18 release tester owns confirmation on the oldest phone. There is no earlier
matched control here to establish a regression.

Each hosted operation below has one sample per simulator, in milliseconds.
Both playback windows recorded zero stall notifications.

| Simulator | Empty open / reopen | Upgrade open / reopen | Import / refresh | Checkpoint / reopen | Playback window / lag |
| --- | ---: | ---: | ---: | ---: | ---: |
| iPhone 17 Pro | 341 / 16 | 172 / 23 | 850 / 15 | 86 / 21 | 866 / 0 |
| iPad Pro 11-inch (M5) | 452 / 46 | 217 / 38 | 1223 / 25 | 112 / 35 | 1250 / 0 |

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
   Use a screen recording or Instruments App Launch to time launch through usable
   Discover outside XCTest. Verify a real tap opens the show. Record any warm-up
   separately and calculate sample variance with divisor n − 1.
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
