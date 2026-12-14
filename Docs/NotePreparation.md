# Preparing notes for offline search

[4G](https://github.com/johnymontana/better-podcasts/issues/41) protects
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline). Compare
[Offline](../DesignSpike/Previews/offline.png) and
[Search](../DesignSpike/Previews/search.png) in the
[Postcard project](../DesignSpike/BetterPodcastsDesign.xcodeproj) on iPhone and
iPad. Keep **Ready to play** tied to verified files. The extra notes controls
in production work even without an audio download.

## Reproduce the journey

Run the [production tests](../AGENTS.md#build-and-verify) with both selectors.
Require tests in both suites, no skips and zero failures.

```sh
xcodebuild -project BetterPodcasts.xcodeproj -scheme BetterPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -parallel-testing-enabled NO \
  -only-testing:BetterPodcastsTests/IndexJobTests \
  -only-testing:BetterPodcastsUITests/IndexPreparationTests test
```

1. With a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures` and
   `BP_TEST_FEED=normal`, open Acquired. Save Morning ferry, add it to
   Up Next and download it. Choose Offline, turn on Offline mode and
   play the verified file under **On this device**.
2. Under **Prepare for a trip → Notes for search**, tap **Prepare now**.
   Check the pause reason. Stop preparing notes while the episode continues.
   Check that the download remains available. Pause audio, resume preparation
   and wait for one prepared note.
3. Relaunch the same library with `BP_TEST_FEED=offline` and
   `BP_TEST_FORBID_STREAMING=1`. Check Offline mode and the completed count.
   In Search select **On this device**, then search for **lighthouse**.
   Confirm the excerpt, title and audio label. With the file removed, check
   that **All results** still finds the note as **Listing only**.
4. Repeat with large text, dark appearance, VoiceOver and Reduce Motion.
   Check the spoken progress and that Stop and Resume name the notes task.
   Neither control changes the trip pins.

The [store tests](../BetterPodcastsTests/IndexJobTests.swift) use one-row
batches, deliver a batch twice, reopen twice and compare a clean run. They
change the publisher while work is underway, trim a source, discard a passage
and reserve part of a small cap for other work. [ADR-0019](adr/0019-note-passages.md)
explains the switch. The prior episode field remains the fallback until the
new notes generation is published. The app then clears redundant notes in
batches. A new selection reclaims old passages before building replacements.

## Measurements for device review

Reuse `testExpirationAndPressureKeepVerifiedAudioAndListenerState` in
[#24](https://github.com/johnymontana/better-podcasts/issues/24) and
[#29](https://github.com/johnymontana/better-podcasts/issues/29). The
`Index sample` line measures a simulated expiration after the first passage
commit. Compare advancement of the muted local AVPlayer clock with and
without a preparation request. The worker yields to playback. The test then
pauses audio and completes both passages, 46 UTF-8 text bytes total.

| Simulator on iOS 26.5, Xcode 27.2 | Start through cancellation | Process peak RSS | Playback alone, media / wall | With request, media / wall |
| --- | ---: | ---: | ---: | ---: |
| iPhone 17e | 28 ms | 314.7 MiB | 0.934 / 1.013 s | 1.045 / 1.045 s |
| iPad Air 11-inch M4 | 44 ms | 315.25 MiB | 0.933 / 1.011 s | 1.042 / 1.042 s |

Single debug samples on 2026-12-14. RSS includes the test host, framework
caches and earlier tests. This small recovery case cannot establish the
production memory budget, absence of stalls or a background grant.

On the oldest supported phone repeat with 1,000, 5,000 and 10,000 passages.
Keep the cap shared across published, obsolete and staged records. Sample
`IndexJob.usage(in:)` after each commit and record Instruments peak memory,
energy, playback stalls and warm query p95 alongside the playback-only control.
Repeat in Airplane Mode and Low Power Mode, with heat and after first unlock.
On a nonfixture installation schedule a preparation and background the app.
For a delivered `com.johnymontana.BetterPodcasts.notes` task, observe its
expiration handler, unsuccessful completion and next foreground resume.
Verify the cursor, result IDs and file availability after a cold launch.
Record denied or missing grants separately. Hardware and larger workload
evidence remains pending for both release checks.
