# Transcript and guest release checks

[5E · #29](https://github.com/johnymontana/better-podcasts/issues/29) protects
[R1](../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts),
[R2](../DesignSpike/UserStories.md#r2-verify-shared-guest-credits) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume). The device
tester and maintainer record independent decisions on #29. All hardware
evidence and approval are pending.

| Capability | Current decision | Evidence required before approval |
| --- | --- | --- |
| Publisher reading | Keep available independently | Saved timed and plain text open without speech or audio. Only a verified matching file enables a jump. |
| Verified guests | Keep available independently | Two followed shows link to explicit guest roles for the same person. Namesakes, mentions and hosts stay out. |
| Individual speech | **No-go for release** | One selected download passes the device checks below. The evaluation switch works only in Debug on eligible iOS 26+ devices. |
| Bulk speech | **No-go** | No batch control or automatic worker. Require separate sustained-load evidence, reviewed limits and a new approval even after an individual go. |

Leave `BP_EVALUATE_SPEECH` unset for the control. Allow only `BP_EVALUATE_SPEECH=1`
for single-download evaluation in an ordinary Debug app. There is no bulk opt-in.
Missing assets or a failed speech review must leave both reading and guests usable.
See [ADR-0028](adr/0028-local-speech.md), [ADR-0027](adr/0027-transcript-passages.md)
and [ADR-0017](adr/0017-guest-credits.md).

## Reproduce offline

Use the [production command](../AGENTS.md#build-and-verify) on phone and tablet
with `-only-testing:RelatedPodcastsTests/TranscriptRecoveryTests`,
`-only-testing:RelatedPodcastsTests/GuestCreditTests` and
`-only-testing:RelatedPodcastsTests/SpeechJobTests`. Require a positive count
per selector with zero failures and skips. [PR CI](../scripts/ci/test.sh)
requires both recovery tests, guest identity and exclusion cases, speech
expiration and the existing [single-download journey](CI.md#local-speech).

- [Recovery fixtures](../BetterPodcastsTests/TranscriptRecoveryTests.swift)
  use a fresh UUID library, a synthetic AAC file and a held recognizer. Start
  playback during silence and check the speech worker releases the shared
  job slot with its six-second checkpoint intact. Reopen with zero reported
  free space, then a missing locale. Restore assets, finish and reindex.
  Require a single copy of each range, one result for the second cue,
  the same paused position and successful local playback.
- With speech absent, save WebVTT and plain text plus the two feeds with
  guest roles. Reopen offline, seek to the verified cue, read the untimed
  text and inspect credits while playing. Swap in equal-duration AAC with
  a three-second ad shift. Reject the old jump and retain the queue, position
  and saved document. Both reopen paths require zero attempts or dispatches
  at the fixture boundary. The [flight trace](FlightTest.md#traffic-and-recovery)
  checks actual network activity separately.

## Search workload

Use the [weekly or manual job](../.github/workflows/baselines.yml) and
[local reproduction commands](RankingEvaluation.md#reproduce-on-a-simulator).
Read `.transcripts`, `.fixtureSpeech` and `.ranking.overlap` from
`baselines.json`. The exporter rejects missing or duplicate samples. Keep
only the numeric aggregates, workload labels and build metadata. Do not
publish audio, cues, requests, history, paths, device identifiers or raw traces.

The [#24 decision](RankingEvaluation.md) keeps the production vector budget
at zero. No device text limit is approved. Exercise deterministic keyword
search first. Measure experimental hybrid search separately using the same
transcript repository and a fixed 512-dimensional provider. This checks
retrieval cost and excludes actual language model inference. Use #24 for
system encoder and overlapping vector generation measurements.

[The matrix](../BetterPodcastsTests/RankingEvaluationTests.swift) imports
324 shows and 972 starter episodes per store. Each synthetic WebVTT file adds
100 distinct 30-second passages. These are search inputs without alignment
evidence. Verify the stored count. Alternate terms matching 90% and 10% of
the passages and retrieve ten hits. Exclude two warm-ups per mode and use
the 19th of 20 sorted durations through repository return. The default PR
smoke size is 100. Set `TEST_RUNNER_BP_RANKING_MATRIX=1` for the three
scheduled sizes.

## Simulator measurements

On December 14, 2026, the 5E tests on base `6b8aa82` used the iPhone 17e
simulator, iOS 26.5 (23F77), Xcode 27.2 (27B52), Debug and Relate 1.6.0.
One complete matrix took 381 seconds. All keyword runs met the provisional
200 ms target. **All three hybrid runs missed 500 ms** even with the fixture
encoder. Keep production retrieval deterministic. Investigate the cost of
checking vector eligibility against long transcripts before repeating the
experiment. The [notes measurements](RankingEvaluation.md#simulator-measurements)
exercise a different distribution of passages per episode.

| Passages | Source bytes | Warm keyword p95 ms | Warm hybrid p95 ms | Peak RSS MiB |
| ---: | ---: | ---: | ---: | ---: |
| 1,000 | 54,980 | 17.718 | 516.607 | 312.0 |
| 5,000 | 278,900 | 73.871 | 2,582.162 | 389.2 |
| 10,000 | 558,800 | 142.794 | 5,423.863 | 473.0 |

RSS is the host process high-water mark, including earlier sizes. Source
bytes count WebVTT payloads only. An iPad simulator was active during part
of the last run. The separate playback fixture in the same bundle recorded
zero stall notifications and 72 ms clock lag during a short retry. Its
interrupted single-cue draft was 127 bytes and the final two-cue file was
92 bytes. These logical file sizes exclude filesystem allocation, transient
copies and database writes. Check those on hardware before choosing a cap.

## Physical procedure

Use the [#18 matrix](Baselines.md#hardware-run-sheet-for-18). Include the
oldest supported test iPhone on iOS 17 without a model, an eligible iPhone on
iOS 26+ with Intelligence off and on, missing and installed locale assets,
current iOS 27 and iPad. Use clean and upgraded isolated libraries. Repeat
the [single-download check](CI.md#single-download-hardware-check-for-29)
and [verified guest check](CI.md#verified-guests). Use only licensed or
generated speech with known timing references. Keep the media revision,
codec, duration, locale, route, volume, brightness and library fixed per pair.

1. Run the signed matrix selectors at each size and the production flow
   separately. Start disconnected after reboot and first unlock. Measure
   cold launch to a tappable show on Home. Repeat connected in Offline mode
   with the [flight trace](FlightTest.md#traffic-and-recovery) covering the
   app, player, background transfers and speech services. Try a weak connection
   during explicit installation before disconnecting.
2. In [Postcard](../DesignSpike/README.md#postcard-design-system) use
   [the project](../DesignSpike/RelatedPodcastsDesign.xcodeproj) with
   `-preview player`. Compare [Now Playing](../DesignSpike/Previews/player.png)
   → [Transcript](../DesignSpike/Previews/transcript.png),
   [Library](../DesignSpike/Previews/library.png) → Guests and Offline →
   Venice and the Sea → Transcript with the equivalent real downloads.
   Check elapsed time, legible attribution, missing-file recovery and both
   credit links during playback. Test larger text, dark appearance,
   VoiceOver and Reduce Motion on both device families.
3. Run three counterbalanced repetitions per condition. Cool to nominal
   before each. Use a common starting charge band, unplug for battery
   readings and disable unrelated background activity. Time a fixed one-hour
   recording through final publication and search readiness. Match the
   control window to the same wall duration. Record recognition alone,
   playback alone at 1×, playback with an index rebuild requested and
   playback started during recognition. Repeat in reverse order.
   Production should yield to playback. Pause playback, resume and finish.
4. For a simultaneous stress comparison use a separate signed test host
   with the same licensed file and assets. Use the local AVPlayer window
   from `RankingEvaluationTests`. During `measurePlayback`, run
   `IndexJob.advance` batches and a concurrent
   `DeviceSpeech.transcribe(_:locale:fromMS:receive:)` from zero on the
   local URL. Count final ranges only. Compare the same first 60 seconds
   with playback alone, playback plus indexing and playback plus
   speech. Record actual overlap time. Stop competing work on
   any stall. Keep this probe outside the shipping scheduler. Separately
   repeat single-download runs back-to-back over at least three audio hours
   to investigate bulk feasibility without enabling a bulk feature.
5. In independent profiling runs use Instruments Activity Monitor, File
   Activity and Power Profiler or Energy Log. Sample peak resident bytes,
   headroom, energy units, CPU, file sizes and free space at idle, during
   each batch, checkpoint, atomic replacement, publication and reopen.
   Interrupt between generations per [#24](RankingEvaluation.md#independent-device-gate).
   Count live, obsolete, staged and detached passages together using
   `IndexJob.usage(in:)`. Record both vector revisions. Include database
   files and journals, old and new documents, drafts and temporary copies
   at the same instant. Track language asset storage separately.
6. Repeat under Low Power Mode, serious thermal pressure, low storage,
   backgrounding, actual task expiration and a removed locale. Record
   unobserved states as pending. Use the [notes expiration procedure](NotePreparation.md#measurements-for-device-review).
   Verify speech pauses at backgrounding and that completed checkpoints
   survive force-quit. When capacity is known, speech checks for 4 MiB
   free to accommodate overlapping files. Exercise a failed write after a good
   checkpoint too. Restore space, assets or nominal state, resume and check
   the exact boundary, queue, guest results and old and new media revisions.

## Measurement sheet and gates

Record one row per repetition, including failures. Save sanitized aggregates
only. Keep real-time, profiled and simulator runs separate.

```csv
date,tester,build_sha,configuration,model,os_build,locale,asset_state,intelligence,network,power_mode,charging,thermal,brightness,route,fixture_revision,passages,condition,repeat,audio_s,wall_s,paused_s,publication_s,search_ready_s,overlap_s,battery_start_pct,battery_end_pct,control_drop_pp,energy_value_unit,peak_rss_bytes,headroom_bytes,free_start_bytes,peak_extra_bytes,temp_bytes,final_extra_bytes,asset_bytes,cold_ms,keyword_p95_ms,hybrid_p95_ms,stalls,lag_ms,audible_gaps,requests,result,defect,rerun,reviewer
```

- Use completed unique audio hours `H = audio_s / 3600`. Report gross elapsed
  seconds per hour `wall_s / H` and active seconds `(wall_s - paused_s) / H`.
  Report battery draw `(start_pct - end_pct) / H` in percentage points per
  audio hour. Subtract `control_drop_pp / H` for incremental drain, pairing
  recognition with idle and playback combinations with playback alone.
  Report zero-completion runs as paused or failed. Repeat longer if battery
  quantization obscures the change. Never convert a relative energy score
  into battery percentage.
- Report peak additional allocated bytes above the prepared baseline and
  retained bytes after checkpoint, cleanup and reopen, each divided by
  `H`. Record temporary peak separately. Require at most 10,000 total
  passages or the lower reviewed #24 cap, no orphan after reopen and no
  pressure termination, loss of audio, stale cue or duplicate passage.
- Require zero new outbound starts, audible gaps and AVPlayer stall
  notifications, advancing playback and under 500 ms lost media time per
  uninterrupted 60-second window at 1×. Cold launch target is 2,000 ms.
  Warm p95 targets are 200 ms keyword and 500 ms hybrid. A hybrid miss holds
  the experiment independently of deterministic reading and guest lookup.
- For planning, propose no more than 3,600 active seconds and five incremental
  battery percentage points per audio hour, with no memory warnings or
  serious thermal escalation in normal conditions. Agree on device-specific
  memory and storage headroom before testing. These are provisional gates,
  subject to hardware review. Report every miss, median and worst case. Missing
  budgets, evidence or agreement keep the affected speech offer off.
- On #29 record each of the four decisions separately with date, reviewer,
  evidence, limits, linked defects and reruns. A bulk decision also needs
  a reviewed sustained workload cap and interruption policy. A simulator
  pass alone cannot change either speech decision.
