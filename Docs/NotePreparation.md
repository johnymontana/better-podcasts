# Preparing notes for offline search

[4G](https://github.com/johnymontana/better-podcasts/issues/41) protects
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline). Compare
[Offline](../DesignSpike/Previews/offline.png) and
[Search](../DesignSpike/Previews/search.png) in the
[Postcard project](../DesignSpike/RelatedPodcastsDesign.xcodeproj) on iPhone and
iPad. Keep **Ready to play** tied to verified files. The extra notes controls
in production work even without an audio download.

## Reproduce the journey

Run the [production tests](../AGENTS.md#build-and-verify) with both selectors.
Require tests in both suites, no skips and zero failures.

```sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17e' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -only-testing:RelatedPodcastsTests/IndexJobTests \
  -only-testing:RelatedPodcastsUITests/IndexPreparationTests test
```

1. With a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures` and
   `BP_TEST_FEED=normal`, open Acquired. Save Morning ferry, add it to
   Up Next and download it. Choose Home → Offline, turn on Offline mode and
   play the verified file under **On this device**.
2. Under **Prepare for a trip → Notes for search**, tap **Prepare notes**.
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

## Optional sentence embeddings

[4B](https://github.com/johnymontana/better-podcasts/issues/20) adds an
evaluation stage for D3 and L2. Default Search remains deterministic.
[ADR-0022](adr/0022-local-embeddings.md) defines compatibility and
[EmbeddingIndexTests](../BetterPodcastsTests/EmbeddingIndexTests.swift)
exercise the production store. PR CI requires the interruption and fallback
cases in the isolated suite. To run the six cases separately, use the command
above with just `-only-testing:RelatedPodcastsTests/EmbeddingIndexTests`.

In a Debug scheme set `BP_EVALUATE_EMBEDDINGS=1` before launch and keep it
set across relaunch. Enable Offline mode. Choose **Prepare notes** (VoiceOver announces **Prepare notes now**).
The app finishes text first, then tries the local English sentence encoder.
No model installation is requested. Stop, background expiration, playback
and power checks apply between batches. If the encoder fails, keep using
keyword and graph search. Prepare again to retry the optional stage.

Each note reserves one vector slot. Other passage kinds reduce the available
budget. Remaining slots can hold canonical topics. Skip non-English notes.
A matching source hash and encoder fingerprint allow reuse on the next
preparation. The worker hides the vector generation until the last batch
commits. The system model and query use the same local preprocessing.
Downstream ranking must apply the existing hard filters to these scores.

Compare **Search → payment networks → On this device** on both device
families with the [Search mock](../DesignSpike/Previews/search.png).
With the isolated fixture and no downloads expect **No matches** and
**Search all results**. Keep the selected segment and typed phrase visible.
The mock's suggested episodes are illustrative. Repeat the verified
**lighthouse** check above with the encoder unavailable.

### Encoder sample for #24

In `testOfflineSystemEncoderOrTextFallback` the app entered Offline mode
before preparing a synthetic banking note and 11 topic labels. Its
`English sentence` XCTest activity records the encoder revision, width,
vector count, score and wall time through preparation, text lookup, index
inspection and a **payment networks** query. A missing model produces a
separate fallback activity.

| iOS 26.5 simulator, Xcode 27.2 | Revision | Width | Vectors | Relate cosine | Elapsed |
| --- | ---: | ---: | ---: | ---: | ---: |
| iPhone 17e | 1 | 512 | 12 | 0.75719 | 152 ms |
| iPad Air 11-inch M4 | 1 | 512 | 12 | 0.75719 | 156 ms |

Single Debug runs on 2026-12-14. For
[#24](https://github.com/johnymontana/better-podcasts/issues/24), repeat on
physical devices in Airplane Mode and under the connected strict-mode
traffic check. Verify the same cursor after a real background expiration,
playback and Low Power Mode. Repeat with a missing asset. Record warm and
cold encoder time separately from ranking, memory, energy and the judged
corpus results. This small functional sample cannot establish relevance or a
release budget.
