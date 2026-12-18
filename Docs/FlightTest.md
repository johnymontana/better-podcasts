# Offline flight test

[3F · #18](https://github.com/johnymontana/better-podcasts/issues/18) checks
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) together with
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) and
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn).
**Release review is open.** Independent device testing and a maintainer
decision on the app release are pending. A simulator pass covers the production player
with isolated services. It cannot establish actual network silence or audible playback.

## Pull request smoke test

The [isolated CI run](../scripts/ci/test.sh) requires both tests below to pass.
For a focused repeat, use a new result path and an installed simulator.

```sh
out=$(mktemp -d)
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -resultBundlePath "$out/flight.xcresult" \
  -only-testing:RelatedPodcastsUITests/FlightTests/testPreparedPlaylistAcrossStrictRelaunches \
  -only-testing:RelatedPodcastsTests/FixtureIsolationTests/testFlightGuardRejectsFixtureRequest test
xcrun xcresulttool get test-results tests --path "$out/flight.xcresult" |
  jq -r '.. | objects | select(.nodeType == "Test Case") | [.nodeIdentifier,.result] | @tsv'
```

Require a nonzero count per selector, zero failures and zero skips.
[FlightTests](../BetterPodcastsUITests/FlightTests.swift) uses a fresh
`BP_TEST_LIBRARY` UUID, [baseline catalog](../BetterPodcasts/Fixtures/BaselineFixture.swift),
[pair-1 discussion](../BetterPodcasts/Fixtures/FixturePairDiscussion.json),
three 30-second silent clips and disabled model readiness.

1. On fixture Wi-Fi create Flight with Acquired clips 1, 2 and 3. Download 1
   manually. Prepare the list and interrupt transfer 2. Check two ready files
   and one minute before and after termination. Retry and check three files,
   **Available offline** and 1 minute, 30 seconds at 1×.
2. Enable Offline mode, terminate and cold launch on the same library.
   Keep fixture responses available. Check Settings, search Acquired and
   inspect the positive mention. In Library → Flight, confirm both pins on
   clip 1 and release the manual pin. Check that all three files remain
   ready. Play from Offline, pause and seek to about 20 seconds.
3. In Now Playing → Up Next, move 3 ahead of 2. In Library → Up Next,
   release 3's last pin. Try 3, stay offline and verify the order and elapsed
   time. Relaunch with disconnected feed responses.
   Check 1's position, two ready files, about 40 seconds left and missing 3.
   **Available offline** must disappear. Skip 3 explicitly, play 2 to completion
   and relaunch. Expect only the remainder of 1 in the estimate and only
   confirmed playback in History.

From the first strict launch, `BP_TEST_FORBID_REQUESTS=1` makes
[fixture dispatch](../BetterPodcasts/Services/FixtureServices.swift) fatal for
feed, artwork, transcript, audio transfer and remote player requests. External handoffs
always fail in fixtures. The [negative control](../BetterPodcastsTests/FixtureIsolationTests.swift)
injects an otherwise valid fake transfer and records the denial instead of
terminating XCTest. The [answer tests](AnswerEvaluation.md#pull-request-checks)
also probe an otherwise valid transcript and repeat strict playback with missing
language assets. Removing the guard makes the controls fail. The
[policy tests](../BetterPodcastsTests/OfflinePolicyTests.swift) additionally
count starts and held task resumes through policy transitions.

### Installed upgrade

For L1 and L2, run from the repository root with both `6b3248d` and the
candidate commit available. Use a local checkout, Xcode, `jq` and the
iPhone 17 simulator runtime for iOS 26.5.

```sh
out=$(mktemp -d)
bash scripts/ci/upgrade.sh "$out"
```

The [script](../scripts/ci/upgrade.sh) creates and deletes its own simulator.
It builds Git archives of `6b3248d` and HEAD, adding the [probe](../scripts/ci/InstalledUpgradeTests.swift)
only to the disposable hosted test targets. Xcode installs each Debug product
with the same `com.johnymontana.BetterPodcasts` identity. The XCTest host has
a temporary UUID library. A separate AppModel uses the actual app defaults,
`Application Support/BetterPodcasts.rl` and `Application Support/Downloads`.
The probe substitutes local fixture services and mutes the player.

Only the old build prepares the library. It names the playlist with a fresh
UUID, removes the current clip’s manual pin and checkpoints offline. Require
one passing seed test and two passing offline tests in separate processes.
The new build must find the existing file before opening it, with no setup
flag, uninstall, reset or copy back. Check the unique playlist, ordered IDs,
download inodes and sizes, playback clock and preferences. Retain only
redacted outcomes. The script leaves its source copies, results and build
files under the supplied temporary directory.

For a separate check of legacy migration, current libraries and recovery,
run the following on a disposable simulator. Expect seven passes.

```sh
out=$(mktemp -d)
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -resultBundlePath "$out/reopen.xcresult" \
  -only-testing:RelatedPodcastsUITests/LibraryReopenTests \
  -only-testing:RelatedPodcastsUITests/PostcardShellTests/testAppearancePersistence \
  -only-testing:RelatedPodcastsUITests/PostcardShellTests/testLibraryOpenRetryAndSafeSupportCodes \
  -only-testing:RelatedPodcastsTests/LibraryStoreTests/testStartupFailureRedactionAndRetryPreserveLibrary \
  -only-testing:RelatedPodcastsUITests/TripJourneyTests/testPreparedQueueKeepsPausedDownloadAcrossStrictRelaunch \
  -only-testing:RelatedPodcastsUITests/CachedBrowseTests/testEarlyTapKeepsAcquiredOpenThroughPreparation test
```

### Simulator evidence

**Rename rehearsal · December 16–17, 2026.** Debug 1.0 (1) ·
`6b3248d` → `1adf50a` · local Xcode 27.3 (27C47) · iPhone 17 Simulator,
iOS 26.5 (23F77). The [Home launch comparison](Baselines.md#home-launch-comparison)
uses separate runs.

- **Installed upgrade · 3/3.** Both offline opens kept one follow, saved
  episode 2, the unique playlist (4 → 5 → 6 → 1), Up Next (3 → 2) and episode
  1 paused at 0:09. All four trip files were ready. Only the playlist pinned
  episode 1. On the second open, local playback advanced past 9.5 seconds.
  The store path and all six download inodes and sizes survived. Both builds
  used the same `.downloads` session and `.notes` task identifiers and read
  the synthetic `.transfer.v1` file attribute.
- **Appearance and coexistence.** The upgraded app had no stored override
  (System). The probe wrote Dark to standard defaults and waited for the
  change to reach disk before reopening. Both products installed together.
  In a separate check, the design app’s Settings showed System while the
  production app launched directly into dark Home with six downloads.
- **Flight and control · 2/2.** The control recorded exactly one denial of
  a valid fixture transfer. The journey passed with no forbidden dispatches
  after updating its old rounded-minute check to use the spoken duration
  and targeting the player’s Up Next button. The strict return showed Flight
  at 3 of 3 ready and 1:30 after releasing clip 1’s manual pin. Releasing
  clip 3’s last pin withdrew **Available offline**. The failed start preserved
  the order and bookmark. After relaunch 40 seconds remained, then 10 seconds
  after completing clip 2. History excluded clip 3.
- **Reopen and retry · 7/7.** With a fresh test UUID per journey, the current
  and legacy fixtures each passed three cold and warm pairs after the initial
  launch. Both kept the follow, saved Second, Road and queue order, paused
  First at 0:23, one download and Offline mode. The early tap opened Acquired
  while preparation was held. Hosted and UI checks covered a failed open,
  safe support codes and retry. The picker followed System and retained
  explicit Light and Dark choices across launches.
- **Queue after strict relaunch.** The Offline capture showed two downloads
  with 0:57 remaining at 1×, Local episode 1 paused and the single remaining
  Up Next item ready (0:30). Resume advanced the clock. Only Local episode 2
  remained queued.

Keep the [physical run sheet](#physical-run-sheet) open for signed installation
and background transfer continuity, traffic traces, audible playback, lock
screen controls, interruptions, accessibility and the oldest supported phone.
The simulator tests use synthetic recordings and intercept requests.

#### Earlier flight evidence

December 14, 2026 · `cb15b21` · BetterPodcasts Debug 1.0 (1) · Xcode 27.2
(27B52) · iOS Simulator 26.5 (23F77). The flight journey and forbidden
transfer control each passed once on iPhone 17 Pro and once on iPad Pro
11-inch (M5). Zero failures or skips in both final bundles.
The strict guard observed no fixture dispatches. Both runs recovered the
interrupted download, retained the reordered queue and saved position after
a failed start, and restored completion in History. The later [hosted CI run for `51b1c1f`](https://github.com/johnymontana/better-podcasts/actions/runs/49522217932)
passed the isolated player suite, including the flight test. Physical checks
remain open. Include the [Up Next re-preparation case](Delivery.md#evidence-and-sign-off)
from review when testing on the device.

On earlier iPad Pro and iPhone 17 Pro simulator runs, XCTest sometimes
could not tap **Remove download** in Now Playing. The iPad recording
showed the checkmark. The flight test uses the playlist row to verify pins
before playback. On each device, also open Now Playing, tap the checkmark
and verify both pin choices with touch and VoiceOver before releasing either.
Record any failure and retest after a fix.

In a separate iPhone 17 simulator run on iOS 26.5, choosing **Stay offline**
from the player sheet returned to Offline. The mini player still showed
0:20. Check the return route and VoiceOver focus on hardware. The test
checks recovery from Library, where the queue stays visible.

### Relaunch and local resume

December 15, 2026 · BetterPodcasts Debug 1.0 (1) · `211fa16` · Relate 1.6.0 ·
Xcode 27.2 (27B52) · Simulator 26.5 (23F77). The iPhone 17 passed 42 hosted
and four UI tests in a separate run from the [launch timing](Baselines.md#discover-launch-comparison).
The iPad (A16) passed the UI check for [#50](https://github.com/johnymontana/better-podcasts/issues/50).
No failures or skips. The following command uses the renamed targets.
To repeat on the tablet, change the destination and keep only the last selector.

```sh
out=$(mktemp -d)
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=26.5' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -resultBundlePath "$out/recovery.xcresult" \
  -only-testing:RelatedPodcastsTests/LibraryStoreTests \
  -only-testing:RelatedPodcastsTests/EpisodeRepositoryTests \
  -only-testing:RelatedPodcastsTests/TextSearchTests \
  -only-testing:RelatedPodcastsTests/DownloadManifestTests/testFilenameAloneCannotRestoreReadiness \
  -only-testing:RelatedPodcastsTests/DownloadManifestTests/testMigrateManualDownloadAndRecheckMissingAudioAfterRestore \
  -only-testing:RelatedPodcastsTests/FixtureIsolationTests/testBaselineFeedsStayIsolated \
  -only-testing:RelatedPodcastsTests/TripPreparationTests \
  -only-testing:RelatedPodcastsTests/TripDraftTests \
  -only-testing:RelatedPodcastsUITests/LibraryReopenTests \
  -only-testing:RelatedPodcastsUITests/CachedBrowseTests/testEarlyTapKeepsAcquiredOpenThroughPreparation \
  -only-testing:RelatedPodcastsUITests/TripJourneyTests/testPreparedQueueKeepsPausedDownloadAcrossStrictRelaunch test
```

- **#59 · D1, L1.** On a separate small fixture with preparation held, XCTest
  started the tap action 2,705 ms after launch began and synthesized the
  event at 2,786 ms. Acquired was open by 4,600 ms. Following released the
  listings and artwork. One local episode appeared, Search found it and
  Discover returned to the followed show.
- **#60 · D1, L1, L2.** [LibraryReopenTests](../BetterPodcastsUITests/LibraryJourneyTests.swift)
  terminated the app after opening each new current-schema or revision-zero
  fixture, before import. Across three cold and three warm launches per library
  the dated snapshot and paused bookmark returned. Each pair retained the
  follow, save, playlist and queue order, one download, 1.25× and Offline mode.
  [Hosted tests](../BetterPodcastsTests/LibraryStoreTests.swift) separately
  modeled a failed checkpoint after publication, cancellation and background
  save around index creation. Reopening twice per case preserved the complete
  972-entry revision, listener state and verified manual pin. Malformed and
  future versions stayed closed without a reset.
- **#50 · L1, L2.** Re-preparing Up Next retained two downloads on
  both simulators. The queue went from two of two ready to one of one.
  After relaunch with requests forbidden, Play advanced the first clip past
  its bookmark and only the second remained queued. The
  [pin tests](../BetterPodcastsTests/TripPreparationTests.swift) also covered
  failed starts, confirmed advancement and independent pins.

A disposable Debug copy of `211fa16` held startup at five boundaries for
separate XCTest process terminations on iPhone 17. Each run waited for the
stage marker, called `terminate()`, confirmed the process stopped and
reopened the same temporary library twice without the hold or seeding flags.

| Stop after | Test library | Reopens passed |
| --- | --- | ---: |
| Migration batches, before publishing the schema version | Empty and revision zero | 4/4 |
| Media restore, before service attachment | Fresh current schema and revision zero | 4/4 |
| First committed batch of 64 listings | Same two origins, new fixtures | 4/4 |
| Publication and metadata cleanup, before checkpoint | Same two origins, new fixtures | 4/4 |
| Index commit, before search backfill | Same two origins, new fixtures | 4/4 |

All ten probes passed without failures or skips. Each reopen required Offline
mode, no fixture dispatches, the expected 972 distinct listings, a search hit
and exact library equality. Where present, the manual pin, verified file and
paused player also returned. Host free space was about 40 GiB during the
probe. These controlled interruptions did not reproduce the intermittent
[#60](https://github.com/johnymontana/better-podcasts/issues/60) failure.
They do not establish its cause or recovery from a real storage fault.

### Interrupted schema checkpoints

December 16, 2026 · [#60](https://github.com/johnymontana/better-podcasts/issues/60)
· D1, L1, L2 · Relate 1.6.0 · Xcode 27.3. A local macOS Swift process used
the pinned framework and disposable single-file stores. The earlier tests
stopped **between** operations. This experiment stopped **inside** a checkpoint.

1. Checkpoint a saved episode with an ID constraint, commit a full-text
   index and a new playback position, then checkpoint again. Observe the
   selected bundle catalog read-only from a second process. Terminate the
   fixture writer as soon as the manifest entry changes while the schema
   mirror entry still references its previous object. Reopen twice.
2. Repeat on a private 128 MiB HFS+ disk image, limiting free space only
   inside that image. Release the space before retrying. Compare with a
   data-only change and a regular index. Repeat using the app's previous
   six schema statements, four search indexes and a synthetic 324-show,
   972-episode graph with ordered playlists and listener state.
3. Run the same stop against the new [schema installer](../BetterPodcasts/Model/LibrarySchema.swift).
   Include a committed listener edit still in the write-ahead log. Compare
   the active file byte for byte before retry, then verify the edit, follows,
   saved state, current episode, speed, ordered membership and episode count.

| Condition | Previous in-place checkpoint | Staged checkpoint |
| --- | --- | --- |
| One episode, normal space | 4/4 mirror mismatches | 4/4 originals unchanged, both reopens passed |
| One episode, limited space | Mismatch with 48 and 256 KiB free | Both reopens passed at 80, 96, 128 and 256 KiB |
| 972 episodes, normal space and 1 MiB free | Mismatch in both cases | Both originals unchanged, both reopens passed per case |
| 972 episodes, 256 KiB free | Not run | Copy failed for space, original unchanged, both reopens passed after freeing space |

Both regular-index interruptions reproduced the mismatch. All four
data-only controls reopened. Disk exhaustion alone failed earlier in the
write and did not reproduce the mismatch. The [engine](https://github.com/relatedb/relate/blob/2b535825d8217c709bbf6ce0a199e62317afa9b7/relate/relate-storage/src/schema_files.rs)
checks the derived mirror against the newly published checkpoint before
replaying later writes. This explains a repeatable failure mode. The exact
timing of the original incident is unknown.

[ADR-0037](adr/0037-schema-publication.md) describes the publication rule.
The [schema tests](../BetterPodcastsTests/LibrarySchemaTests.swift) check
conflicting same-name rules, optional vector preparation and a blocked staging
path. The [store tests](../BetterPodcastsTests/LibraryStoreTests.swift)
confirm cancellation and insufficient space at the publication boundary,
two reopens with verified audio and retry on the same app model after a
manifest read failure. A primary bundle already failing verification
still needs engine-supported recovery. Two retries of each mismatched large
fixture left its bytes unchanged. Never substitute a staging copy on retry.

On the iPhone 17 simulator with iOS 26.5, the current and upgraded libraries
each passed three cold launches and three warm activations. The UI checks
verified the paused bookmark, follow, save, both ordered lists, 1.25× speed,
Offline mode and local audio. The disk image tests exercised storage faults
separately. Signed-device testing remains under [#18](https://github.com/johnymontana/better-podcasts/issues/18).

## Physical run sheet

The independent #18 tester should copy one sheet per OS build, candidate SHA,
device, library origin, connectivity and model condition. Use a dedicated
install and test account where needed. Keep only counts, relative times,
synthetic labels and redacted evidence references. Exclude raw traces, device
IDs, URLs, user content, episode names, history and transcript text.

| Field | Record |
| --- | --- |
| Test identity | Date, tester, reviewer, model, OS build, app version, build configuration, SHA |
| Inputs | Fresh or previous build, seed revisions and counts, content approval, storage, network, power, installed assets, Intelligence state, audio route |
| Each step below | Expected, observed, elapsed time, pass / fail / pending, sanitized evidence reference, defect and owner |
| Trace summary per interval | Tool, coverage, starts by service, earlier tasks and bytes delivered, resumes, remote player items, new connections, handoffs, gaps |
| Offline state before and after | Pin reasons, verified and missing counts, unique bytes, remaining seconds, rate, queue and resume checks using A/B/C |
| Decision | Open issues, fixed SHA and rerun reference, reviewer, dated maintainer go/no-go |

Use the [#7 device matrix and timing sheet](Baselines.md#hardware-run-sheet-for-18).
Include the oldest iOS 17 test phone, an eligible iOS 26+ phone with Intelligence
off and on, iOS 27 without a transcription locale and iPad. Run fresh without
installed models and upgrade a disposable library with a manual download,
follow, save, position and queue. Preserve them across two launches.
Repeat the journey with Apple Intelligence disabled. Leave app answers off.
Use production services without test environment overrides for real traffic.
Keep separate records for the signed fixture tests and release candidate.

### Launch and resume checks for #18

**Device evidence pending under #18.** The numbers below trace the original
implementation issues. On December 15 no authorized test hardware
was connected and [#18](https://github.com/johnymontana/better-podcasts/issues/18)
had no matching device results. The independent #18 device tester owns all three
reruns on the [device matrix](Baselines.md#hardware-run-sheet-for-18). Record
the fields above for each condition. Use new disposable installs and repeat
on connected strict Wi-Fi and after the disconnected reboot in steps 3–4 below.

1. **#59 · First show on Home.** Run the [launch comparison](Baselines.md#hardware-run-sheet-for-18)
   including the oldest iPhone. Tap Acquired as soon as the shelf responds.
   Expect that show throughout preparation and after a round trip to Search.
2. **#60 · Interrupted launch.** Run the two reopening tests above with a fresh
   test library each. For separate signed Debug runs, use `BP_TEST_MODE=baseline`,
   `BP_TEST_FEED=offline` and a new `BP_TEST_LIBRARY` UUID per interruption.
   Seed the listening state on the first launch only with
   `BP_TEST_RETURNING_LISTENER=current` or `legacy`. Omit it for an empty
   install. Use the empty and legacy cases for migration.
   Pause at one boundary per run using Xcode breakpoints. Stop the app during
   the private schema checkpoint, before its atomic publication, before
   migration publication, after media restore, after the first committed
   seed batch, before the import checkpoint or before search backfill.
   Remove the breakpoint and any one-time fixture seeding flags.
   Keep the UUID and reopen twice. Repeat three cold/Home/activate pairs,
   backgrounding and locking during publication. Check the last complete
   snapshot, search, follow, save, playlist and queue order, bookmark, speed
   and verified audio each time. Repeat with ample space and under storage
   pressure on disposable hardware. On failure retry the same store, preserve
   it privately and record only the stage, bounded code and storage condition.
3. **#50 · Up Next.** Repeat the last UI selector on both device families.
   For the release candidate, use a new queue and two files with no existing
   pins. In Discover → Acquired use Play Last for A then B. Choose
   Home → Offline → Up Next → Make available offline → Prepare now. Check two files
   and two of two ready. Turn on Offline mode. Start A, pause after the clock
   advances and prepare the remaining queue again. Require two files with B
   alone pending and ready before and after relaunch. Resume A locally past
   its bookmark. Fail B's start and check that order, bookmark and A's audio
   survive. Restore B, advance successfully and check A's queue pin releases.
   Repeat with a second pin on A and verify it keeps A playable.

Stop the release review and escalate any lost state, unsafe recovery or
forbidden dispatch to the #18 maintainer. Preserve the original library.
Never reset, rewrite the schema or remove database files to pass a test.
Keep the [#42 review](Delivery.md#evidence-and-sign-off) independent.

### Traffic and recovery

1. Start a device-wide Instruments network recording before opening the app.
   Include the app, background URLSession service and media processes. Pair it
   with a capture on a controlled test network. Establish a quiet baseline.
   In a separate instrumented pass count dispatches at the feed, artwork,
   download resume, AVPlayer remote item and link boundaries. Correlate task
   lifetimes and relative times with the trace. Confirm each probe is visible
   by refreshing an uncached feed, fetching a new cover, streaming and starting
   a background transfer online. A blind spot is pending evidence.
2. Prepare A/B/C on Wi-Fi with A pinned both manually and by the playlist.
   Use distinct covers for two shows. Check [#14 file recovery](MediaDownloads.md#physical-release-check)
   and [trip preparation](MediaDownloads.md#trip-preparation). Background and
   lock mid-transfer. Interrupt connectivity, cancel one and let another finish
   while suspended. Check a single committed file and completion per success,
   with no resurrection of canceled work. Repeat without a debugger. Retry
   after low storage, Low Power Mode and a poor connection. Verify that a
   partial file contributes no ready bytes or time.
3. Enable [strict mode](MediaDownloads.md#connected-device-procedure) during
   remote playback and a transfer. From the switch onward require **zero new
   app requests**, transfer resumes, remote player items or external opens.
   Separate earlier in-flight bytes and unrelated system traffic. Wait for the
   paused caption. Leave Wi-Fi connected, cold launch and follow the routes
   below. Try an uncached cover, pull to refresh, a website link and missing
   audio. Expect a local explanation or placeholder. Count every new start,
   including reused connections. Investigate any unattributed traffic.
4. Repeat disconnected. Close the app, enable Airplane Mode, explicitly turn
   off Wi-Fi and cellular data, reboot, unlock once and verify isolation before
   launching. Repeat the same routes and listen through the prepared queue.
   For a separate Bluetooth pass leave both data paths off. Verify
   [#17 artwork](MediaDownloads.md#offline-artwork) across rapid switches,
   including a missing cover. Check lock-screen play, pause, seek and Next,
   a call interruption, headphone removal and route changes as in
   [player controls](MediaDownloads.md#player-controls).
5. Repeat with B missing in a disposable library. Seek A, reorder and attempt
   B. Check [queue recovery](MediaDownloads.md#queue-recovery) after Retry,
   Stay offline, termination and relaunch. No stream, new history, position
   reset or order change on failure. Explicit Skip advances once to C. Finish
   and relaunch. Release one pin on A and verify the other keeps it playable.
   Count each usable file once. Sum unfinished remaining seconds divided by
   playback speed, round up to minutes and account separately for unknowns.
6. Reconnect while strict mode remains enabled and repeat the zero-start check.
   Turn it off explicitly. Check eligible transfers resume and canceled ones
   stay canceled. Restore B with a download and verify local playback again
   offline. A paused stream and a blocked website should stay idle.

### Postcard and performance

Use the [Postcard project](../DesignSpike/RelatedPodcastsDesign.xcodeproj)
with `-preview offline` and the [design guide](../DesignSpike/README.md#postcard-design-system).
On iPhone and iPad repeat at accessibility text sizes, in dark appearance,
with VoiceOver and Reduce Motion. Record each result, including portrait,
landscape and narrow iPad layouts where available.

| Production route | Check |
| --- | --- |
| [Home](../DesignSpike/Previews/first-run.png) → show and [Discover](../DesignSpike/Previews/discover.png) → Settings | First show is tappable. Listings differ from downloads. Both Settings and Offline speak the same switch state. |
| [Library](../DesignSpike/Previews/library.png) → Playlists → Flight | Add and move controls remain reachable. The mini player retains the saved position. |
| [Offline](../DesignSpike/Previews/offline.png) → Prepare for a trip | Counts, times, missing items and transfer actions wrap and read in order. |
| [Search](../DesignSpike/Previews/search.png) → Acquired → [discussion](../DesignSpike/Previews/thread.png) | Trace the source and reply. Check On this device hides missing audio. Withheld text never implies endorsement. |
| [Now Playing](../DesignSpike/Previews/player.png) → Up Next | Hear elapsed and remaining time, adjust position and reorder. Time advances with decorative motion reduced. |

On the oldest test iPhone require a tappable show on Home within **2,000 ms** of
cold launch and **200 ms p95** or better for warm keyword search. Attach the
[#7 launch samples](Baselines.md#hardware-run-sheet-for-18) and
[#12 keyword samples](DiscoveryChecks.md#hardware-checks-for-18), including
first unlock, three cold/warm launch pairs, twenty cold/warm query pairs,
sample variance, corpus sizes, thermal state, memory, energy and stalls.
Report first visible search results separately from the repository timer.
[Current simulator cold samples](Baselines.md#home-launch-comparison)
still exceeded two seconds including XCTest overhead.
[Simulator keyword timings](DiscoveryChecks.md#measured-keyword-search)
cannot establish the oldest phone's p95.

### Release decision

For every failed assertion file a linked defect with owner, affected build,
sanitized reproduction, expected and observed counts and rerun requirement.
Repeat failed runs after each fix. Any strict violation requires fresh connected
and disconnected traces. Keep #18 open while evidence, defects or reviews are
outstanding. Use the [December 15 approval](../Data/Discussion/2026-12-15/Review.md)
and [checksums](../Data/CatalogRelease.sha256) for #4 and #8. Before refreshing any
feeds, check all 977 starter listings offline. Verify that Acquired and Hardcore
History share two contributors. Comment text remains withheld.
Check that possible matches are labeled separately from confirmed episodes. Require independent
review of the device sheets, content and traces plus a dated maintainer
go/no-go before claiming readiness.
