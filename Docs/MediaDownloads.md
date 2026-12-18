# Verify local audio

[3B · #14](https://github.com/johnymontana/better-podcasts/issues/14) protects
[L2 · Prepare and play offline](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
Compare the [Postcard Offline screen](../DesignSpike/Previews/offline.png) and
[Discover](../DesignSpike/Previews/discover.png) with Home → Offline → On this device
and Discover → show → episode in the current player. The badge and the playable
list must agree. See [Trip preparation](#trip-preparation) for the dashboard totals.

## Recovery after an interruption

Follow [ADR 0037](adr/0037-schema-publication.md) for publishing an upgraded library
and [ADR 0038](adr/0038-transfer-recovery.md) for matching a transfer to its recording.
Use the [interruption procedure](FlightTest.md#launch-and-resume-checks-for-18)
to verify both across relaunch. The [retry follow-ups](Delivery.md#download-recovery)
track incomplete recovery after a failed manifest write and how a blocked retry is reported.

## Simulator

Run the production scheme with the bundled audio and temporary Relate stores.

~~~sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test \
  -only-testing:RelatedPodcastsTests/DownloadManifestTests \
  -only-testing:RelatedPodcastsUITests/NavigationTests/testSaveDownloadPlayAndRelaunch
~~~

Require both selectors to execute and pass. The UI test saves, downloads and
plays Morning ferry. After relaunch it checks the paused position, playlist,
Saved badge and a single available file in Offline. The unit tests exercise
real file moves and Relate commits. They supply local HTTP responses, suspended
tasks and callback errors. No publisher request is required.

[ADR-0006](adr/0006-media-manifest.md) defines the upgrade and recovery rules.
The crash tests stop before the rename or after the rename but before the
ready transaction. Reopening twice must yield a single playable file, the
same history and the same elapsed time. The replacement test changes PCM
samples under the same episode identity and checks the new SHA-256 revision.

[ADR-0038](adr/0038-transfer-recovery.md) covers a background transfer
that finishes before the first episode or manifest write. Its episode and
task ID travel with the audio until the ready manifest commits. Relaunch
offline after a failed library open or an interrupted move. A blocked
destination must leave the staged file, Saved status and elapsed time
intact. After unblocking it, reopen twice and check that the verified file
plays. Cancellation and a newer task take precedence over an older file.
The app cannot identify an older orphan file without any episode metadata.

## Offline mode

[3A · #13](https://github.com/johnymontana/better-podcasts/issues/13) covers
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline) in the production
player. Compare both switches, their captions and the missing-audio alert with
[Postcard](../DesignSpike/README.md#postcard-design-system) at
`-preview offline`. The production screen keeps individual transfers here.
Open Offline from Home, Library or the wide iPad sidebar. Home and Discover
both open Settings. The totals and trip controls share this policy.

~~~sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test \
  -only-testing:RelatedPodcastsTests/OfflinePolicyTests \
  -only-testing:RelatedPodcastsUITests/OfflineSwitchTests
~~~

Require both classes to execute with zero failures. Use the same UUID on
relaunch. The [policy tests](../BetterPodcastsTests/OfflinePolicyTests.swift)
count dispatches to the fixture feed, artwork, remote player item, link handler
and transfer service. The task spy also counts resumes. The
[switch tests](../BetterPodcastsUITests/OfflineSwitchTests.swift) use
`BP_TEST_FEED=hanging` and `BP_TEST_DOWNLOAD=hanging` to exercise the controls
while work is active. Fixture audio is silent. These checks cannot measure
traffic from AVFoundation or the iOS background session.

Use a fresh fixture library with `BP_TEST_DOWNLOAD=hanging`. Turn on Offline
mode and find Morning ferry in **Search → All results**. Open the listing and
tap **Download options**. Check the warning about pending downloads. **Stay
offline** should leave the query, queue, playback and transfer counts unchanged.
Repeat with **Turn off and download**, then check progress and **Cancel download**.

### Connected device procedure

For [#18](https://github.com/johnymontana/better-podcasts/issues/18), test
[ADR-0011](adr/0011-offline-mode.md) on a connected iPhone and iPad with
disposable libraries and production services. Record the build, hardware, OS,
network, counts and pass or fail for each step. Avoid saving requests or media
content. Compare light and dark, accessibility text sizes, VoiceOver switch
states and the recovery actions, and Reduce Motion.

1. Attach Instruments to observe app network activity. Include background
   transfers and streaming in the checks. Establish a positive control with a
   new publisher refresh, an uncached cover, a stream and an audio download.
2. Queue two episodes. Start two transfers and a stream. Switch on Offline mode
   while a publisher request is active. Check that the switch is disabled
   during the transition, then shows the paused message. Count **zero new
   requests** from the switch onward. Distinguish bytes in flight from new
   starts. Verify the saved position and queue order. Cancel one paused
   transfer. Keep a second one pinned.
3. Leave Wi-Fi on. Cold launch with the preference still enabled. Check both
   switches. Open a show with uncached art, pull to refresh, navigate a saved
   discussion and attempt its website link. Check for cached data or local
   explanations, no browser handoff and zero new requests.
4. With the stream restored paused, use lock-screen Play and interrupt and
   resume audio. Expect no remote audio, art fetch, transfer resume or queue
   changes. Choose **Stay offline** on missing audio. Repeat the toggle
   during downloaded playback and check that the clock continues advancing.
5. Turn off Offline mode. Confirm only eligible transfers resume. The stream
   stays paused. Check explicit playback, then repeat with **Turn off and
   download**. Relaunch disconnected and verify the resulting file plays.

## Queue recovery

[3C · #15](https://github.com/johnymontana/better-podcasts/issues/15) protects
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
[ADR-0013](adr/0013-confirmed-playback.md) ties queue advancement to actual
playback after the resume seek. Compare [Postcard Library](../DesignSpike/Previews/library.png)
and [Now Playing](../DesignSpike/Previews/player.png) with the production
route Offline → Offline mode → Library → Up Next. Use the missing second
episode in place of the prototype’s “Who Owns the Ocean?”.

~~~sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test \
  -only-testing:RelatedPodcastsTests/PlaybackStartTests \
  -only-testing:RelatedPodcastsUITests/QueueRecoveryTests
~~~

Require both test classes to run and pass. The unit tests checkpoint and
reopen real temporary libraries after failures, cancellations, a retry,
reordering and completion. The UI tests use fresh UUIDs. One starts with
baseline clips 1 and 3 and a missing clip 2. Its fixture refuses any stream request
with `BP_TEST_FORBID_STREAMING=1`. Retry should preserve the queue while
clip 2 is missing. Skip should move to clip 3. Downloading the missing file
requires an explicit return online. In the separate retry case, use
`BP_TEST_DOWNLOAD=partial` to interrupt the second transfer. Tap **Retry
download** in episode details and wait for **Downloaded**. The queue, current
episode and position should stay intact until you explicitly play clip 2.

For [#18](https://github.com/johnymontana/better-podcasts/issues/18) repeat on
physical iPhone and iPad. Record build, OS, connectivity and observed results
without retaining media details or listening data.

1. Prepare three queued episodes with only the first and third downloaded.
   Seek into the first, pause, reorder twice and relaunch in Airplane Mode.
   Verify the position and exact order before resuming.
2. Let the first item finish as you press Next on the lock screen. Confirm
   one completion and one recovery prompt, no new history entry and both
   remaining items in place. Skip once, interrupt playback, then resume.
3. Repeat on a connected device with Offline mode enabled. Check for zero
   remote player starts. Restore a temporarily inaccessible file and choose
   Retry. Expect one start at its prior position. Check larger text, VoiceOver
   action labels, Reduce Motion and dark appearance on both devices.

## Trip preparation

[3D · #16](https://github.com/johnymontana/better-podcasts/issues/16) covers
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume). Follow
[ADR-0014](adr/0014-trip-pins.md) for the snapshot and release rules.

~~~sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test \
  -only-testing:RelatedPodcastsTests/TripPreparationTests \
  -only-testing:RelatedPodcastsTests/TripDraftTests \
  -only-testing:RelatedPodcastsUITests/TripJourneyTests
~~~

Repeat on iPad. Require each selector to run at least one test and pass.
The [draft tests](../BetterPodcastsTests/TripDraftTests.swift) check preview
changes, retry, confirmation and rollback. The
[pin tests](../BetterPodcastsTests/TripPreparationTests.swift) inject
capacity, time and transfers. They stop after a final unpin commits and
reopen twice to check recovery. The [UI tests](../BetterPodcastsUITests/TripJourneyTests.swift)
use a new `BP_TEST_LIBRARY` UUID per journey. With `BP_TEST_MODE=fixtures`, use
`BP_TEST_DOWNLOAD=partial` to fail the second transfer. Prepare a playlist
of Morning ferry and Crossing the bay. Relaunch with the same UUID and
ordinary transfers, retry the missing item and play it with Offline mode on.
Use `BP_TEST_DOWNLOAD=hanging` to hold a queue transfer for cancellation.

With `BP_TEST_MODE=baseline`, try these separate libraries on both devices.

- Set `BP_TEST_TRIP_QUEUE=20` for the initial launch only. Turn on Offline
  mode and relaunch the same library with `BP_TEST_FORBID_REQUESTS=1`.
  From **No audio downloaded**, open **View Up Next** and go back. Under
  **Prepare for a trip**, expand **Missing audio · 20**. Open the first
  title, choose **Download options → Stay offline** and go back. Expect the
  same expanded list with 0 of 20 ready. Check the last title too.
- Prepare two Acquired episodes in Up Next without manual downloads. Turn
  on Offline mode, play the first and pause. Prepare the remaining queue
  again and relaunch. Expect **2 downloaded**, **1 of 1 ready** in Up Next
  and the first episode paused at its bookmark. Resume it offline.
- Create a playlist and select it in **Prepare for a trip**. Reopen the
  selector, choose **Shows** and search **rest is hist**. Check that **Cancel**
  preserves the playlist selection. Repeat, select The Rest Is History and tap
  **Done**. Changing the count previews a new window without pinning it.

For [#18](https://github.com/johnymontana/better-podcasts/issues/18), record
build, OS, device, connectivity, available bytes and expected and observed
counts on a phone and tablet. Keep real library details out of evidence.

1. Download one episode manually. Put it and two more episodes in a playlist.
   Add an overlapping selection to Up Next. Compare Offline → Prepare for a
   trip → Up Next or the playlist → Make available offline with the
   [Postcard screen](../DesignSpike/Previews/offline.png). Check labels and
   progress with larger text, dark appearance, VoiceOver and Reduce Motion.
2. Check free storage and the estimate. Known file lengths take priority over
   the 128 kb/s estimate. Unknown sizes are separate. On a low-space device
   confirm an incomplete count and retry after freeing space. Switch the
   selector during a transfer. Verify it continues for its original scope.
3. Edit and delete the pinned playlist. Confirm the shared file still shows
   the queue and manual reasons. Change a show's newest episode count. Confirm
   the old pin remains until Prepare now. Cancel during a transfer and reopen.
   Completed files stay. Unfinished items resume only for other active pins.
4. Check 90 minutes remaining at 1.5× displays 1 hr, then scrub forward and
   verify the time decreases. Enable Offline mode, relaunch in Airplane Mode
   and play through the queue. Confirm cached audio plays even without artwork
   or language assets. Release each remaining pin separately and check the
   file disappears only after the last reason is released.

## Player controls

[3G · #38](https://github.com/johnymontana/better-podcasts/issues/38) protects
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline). See
[confirmed starts](adr/0013-confirmed-playback.md) and
[player controls](adr/0018-player-controls.md).

~~~sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test \
  -only-testing:RelatedPodcastsTests/PlayerControlTests \
  -only-testing:RelatedPodcastsUITests/PlayerJourneyTests
~~~

Repeat on iPad. Require a nonzero count for each selector and zero failures.
The [fixture tests](../BetterPodcastsTests/PlaybackStartTests.swift) wake
canceled and active timers with a fake clock. They interrupt and restart a
local clip during a drag, seek repeatedly, inject remote Next and duplicate
finish events, and reopen the library after a checkpoint. The
[UI tests](../BetterPodcastsUITests/PlayerJourneyTests.swift) compare the queue
before and after relaunch and confirm a prepared playlist. Enable Reduce
Motion on both simulators and check the scrubber attachment for the setting.

For [#18](https://github.com/johnymontana/better-podcasts/issues/18) record
the device, OS, build, audio route, connectivity and result of each check on
a physical phone and tablet. Keep episode details out of the report.

1. Download three episodes. Queue them, start the first and lock the screen.
   Compare title, show, elapsed time, speed and paused state across the lock
   screen, mini player and [Now Playing](../DesignSpike/Previews/player.png).
   Scrub and use −15 and +30. With Bluetooth headphones, pause, resume and
   press Next during a drag. Verify one advance and no jump on the next item.
2. Use the system output picker to switch between a speaker and headphones.
   Disconnect the headphones and verify playback pauses. Interrupt playback
   with a call. Resume only when iOS allows and the listener has not paused
   or changed episodes. Repeat while a timer expires. Change episodes before
   a second timer expires and confirm the old timer has no effect.
3. With VoiceOver, adjust Playback position in 15-second steps, listen to
   the elapsed and remaining times and edit Up Next. Check dark appearance
   and larger text with Reduce Motion. Time should advance without decorative
   animation. Check an unknown-length stream has no full-range scrubber.
4. In Airplane Mode play a prepared playlist with a missing first file.
   Cancel a replacement, then confirm and try Retry and Skip. Check the old
   order stays until a successor starts. Relaunch, check the saved position
   and order, and confirm playback waits for Play.

## Physical release check

Assign this run to [#18](https://github.com/johnymontana/better-podcasts/issues/18).
Repeat on a phone and tablet using a disposable library with models off. Record
the build, OS, hardware, connection, available storage and observed counts.
Keep titles, media URLs, library files and listening history out of diagnostics.

1. Upgrade a build with a manual download, playback progress and the episode
   in two lists. In Airplane Mode confirm one badge, one entry, the saved
   position and local playback. Remove one preparation pin. The remaining pins must keep the file.
2. On Wi-Fi start a long download. Background the app and lock the screen.
   Check progress after unlocking. Allow a second download to finish while
   suspended. Verify one background completion after the ready commit and
   one file on relaunch. Count callbacks with debugger breakpoints. Repeat
   without a debugger so iOS can suspend the process normally.
3. Interrupt connectivity, cancel during a transfer and retry. Confirm late
   events cannot undo cancellation or replace newer audio. Check free-space
   handling on a low-storage test device. Retry after making space.
4. Restore the library without its excluded audio. Check that the badge clears,
   the queue and position remain, and tapping Download recovers the file
   online. For a protected file, unlock and retry before assuming it is gone.
5. Repeat with larger text, VoiceOver, dark appearance and Reduce Motion. Check
   the spoken download, progress, cancel and remove actions. On both devices
   verify that the available count matches the files that actually play.

## Offline artwork

[3E · #17](https://github.com/johnymontana/better-podcasts/issues/17) covers
[D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog),
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
[ADR-0020](adr/0020-offline-artwork.md) describes the artwork key and retention rules.
The same show ID and catalog artwork URL select one thumbnail up to 512 pixels
across. The Offline cover count is separate from verified audio readiness.
An unavailable cover leaves a title initial in the app and a headphones icon
in the artwork supplied to system controls.

~~~sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test \
  -only-testing:RelatedPodcastsTests/OfflineArtworkTests \
  -only-testing:RelatedPodcastsUITests/ArtworkJourneyTests
~~~

Require nonzero counts and zero failures per selector. Repeat on iPad. The
[unit tests](../BetterPodcastsTests/OfflineArtworkTests.swift) hold back the
first image during a track change, inspect system metadata and count fixture
requests. They also remove disposable files before reopening a prepared library.
The [UI test](../BetterPodcastsUITests/OfflineSwitchTests.swift) uses the plain
fixture cover with larger text. Compare Discover → [show](../DesignSpike/Previews/show.png),
[Offline](../DesignSpike/Previews/offline.png) → On this device and the mini
player → [Now Playing](../DesignSpike/Previews/player.png) with
[Postcard](../DesignSpike/README.md#postcard-design-system).

For [#18](https://github.com/johnymontana/better-podcasts/issues/18), repeat
on a physical phone and tablet with a disposable library. Record build, device,
OS, connectivity, counts and observed results. Keep media details and listening
history out of traces and reports.

1. On Wi-Fi, use Instruments to confirm an uncached cover makes a request.
   Prepare two shows with distinct covers and put one episode in two prepared
   playlists. Delete one list. Verify a single retained cover and playable audio.
2. Enable Offline mode, wait for the paused status and cold launch with Wi-Fi
   still available. Follow the route above. Lock the phone during playback and
   rapidly switch between shows with the media controls. After each confirmed
   start, match title and cover. Check for zero new image requests. Repeat in
   Airplane Mode. Verify playback continues with one missing thumbnail.
3. Back online, delay the first uncached cover with a slow connection and skip
   to the next show before it arrives. Confirm no stale cover replaces the new
   selection while locked. Repeat with dark appearance, larger text, VoiceOver
   and Reduce Motion. Playback controls must remain usable in each case.
