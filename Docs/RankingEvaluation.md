# Semantic ranking decision

[4F · #24](https://github.com/johnymontana/better-podcasts/issues/24) protects
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea),
[L3](../DesignSpike/UserStories.md#l3-build-a-time-limited-mix) and
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume).

**Retain keyword and graph search. The release budget for semantic vectors is
zero.** Hybrid retrieval found more paraphrases and preserved exact titles.
It also filled 265 slots with repeat shows, against a maximum of 18. Exact
semantic retrieval missed the same diversity requirement and regressed on
titles. The 10,000 passage limit is a provisional ceiling for text indexing
and experiments. No device capacity has been established. Independent
hardware checks and a maintainer decision remain open on #24.

[AppServices](../BetterPodcasts/Services/AppServices.swift) leaves the provider
unset. Only Debug accepts `BP_EVALUATE_EMBEDDINGS=1` for note preparation.
The [experimental ranker](../BetterPodcasts/Model/HybridSearch.swift) is
Debug-only. Search, similar episodes and mixes keep their deterministic
paths. Without a compatible published generation the experiment falls back
to combined search. Leave the switch unset and prepare notes again on an
evaluation library to reclaim unused vectors. See
[ADR-0019](adr/0019-note-passages.md), [ADR-0022](adr/0022-local-embeddings.md)
and [ADR-0024](adr/0024-hybrid-retrieval.md).

## Frozen comparison

Use [search-v1 and its scoring rule](SearchBenchmark.md#frozen-inputs).
The deterministic and experimental suites share the checked digest,
production filters, synthetic verified audio and 44 held-out requests.
No tuning requests participate. Five requests have no eligible answer.
The [exporter](../scripts/ci/ranking.py) compares both candidates independently
to combined on unrounded scores. Require zero violations, no reduction in
either overall score or either score for any answerable exact title, gains of
at least 0.10 in both paraphrase means, and no increase in misses or repeat
slots. Require a real encoder fingerprint. A fallback run cannot qualify.

Each score pair below is Recall@10 / nDCG@10. Repeats count extra slots
for the same show within each request's top ten.

| Mode | Overall | Exact titles | Paraphrases | Misses | Repeats | Violations |
| --- | --- | --- | --- | ---: | ---: | ---: |
| Keyword | 0.594383 / 0.657711 | 1 / 1 | 0 / 0 | 12 | 18 | 0 |
| Graph | 0.594383 / 0.648530 | 1 / 0.982709 | 0 / 0 | 12 | 18 | 0 |
| Combined | 0.594383 / 0.657546 | 1 / 1 | 0 / 0 | 12 | 18 | 0 |
| Exact semantic | 0.771947 / 0.670536 | 0.857143 / 0.674368 | 0.638889 / 0.531699 | 7 | 278 | 0 |
| Hybrid | 0.884768 / 0.812460 | 1 / 1 | 0.722222 / 0.453697 | 3 | 265 | 0 |

## Reproduce on a simulator

Run the [production command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/RankingEvaluationTests` for a short
offline 1,000-passage keyword rebuild and vector replacement check. The
[weekly and manual workflow](../.github/workflows/baselines.yml) opts in to the
full run on iPhone 17 and iPad Pro 11-inch (M5). Use a clean checkout so the
reported revision matches the tested code.

```sh
out=$(mktemp -d)
TEST_RUNNER_BP_RANKING_MATRIX=1 bash scripts/ci/test.sh RelatedPodcasts "$out" baseline "iPhone 17"
python3 -B scripts/ci/baselines.py "$out/RelatedPodcasts.xcresult" --ranking > "$out/baselines.json"
jq '.revision, .device, .cold_discover, .ranking' "$out/baselines.json"
```

Require 15 passes including the [baseline](Baselines.md) selectors,
[benchmark](../BetterPodcastsTests/SearchBenchmarkTests.swift),
[system comparison](../BetterPodcastsTests/HybridSearchTests.swift),
[playback pressure case](NotePreparation.md#measurements-for-device-review),
[ranking matrix](../BetterPodcastsTests/RankingEvaluationTests.swift)
and [transcript measurements and recovery](TranscriptEvaluation.md).
Keep the separate redacted JSON for each simulator for 30 days. The
`ranking` object records corpus revision, fingerprint, aggregate and slice
metrics by mode, failed quality checks, workload samples and release default.
A no-go remains reportable. No queries, episode text, history or device IDs
are needed in the archive.

- The empty control has 324 shows and no episodes. Fresh and upgraded
  libraries each import the same 972 starter episodes. A restored legacy
  follow, queue, playlist and position must survive reopening. Supplement
  the starter with 28, 4,028 or 9,028 synthetic cached listings because
  each episode supplies one note. Run independent stores for keyword and
  hybrid. Count published notes and actual vectors. The English encoder can
  skip other languages. No input text is sent off the device.
- Time store open including migration separately from index preparation.
  Record checkpoint and reopen through library load. Cold search is the
  first request on the reopened store with the encoder already prepared.
  OS caches may be warm. Exclude that request and one further warm-up.
  Alternate a specific show name and a common episode title for 20 warm
  requests. Time through repository results including query encoding and
  ranking, with generation off. Use nearest-rank p95, the 19th sorted time.
  Provisional targets are 200 ms for keyword and 500 ms for hybrid.
- In each store start a muted local AVPlayer clip and rebuild the default
  index in 128-row batches. After the first batch, search again and require
  deterministic fallback. Stress the initial batches for approximately a
  second or until completion. Fail on any stall notification, a stopped
  player, no advancement or 500 ms of lost media time. Finish the rebuild
  and require the same passage count and no vectors. The app normally
  pauses preparation during playback, Low Power Mode and thermal pressure.
  The pressure case checks pause and resume separately.
- Force two deterministic encoder revisions in a second 1,000-note store.
  Inspect the store after the first replacement batch, while two vector
  revisions share the same 1,000 slots. Count both, record process peak RSS
  and require both rankings to remain hidden. Verify the final published
  count. These 512-dimensional test vectors carry no relevance evidence.

## Simulator measurements

December 14, 2026. Debug, Xcode 27.2 (27B52), Relate 1.6.0, iPhone 17
simulator on iOS 26.5 (23F77). Production revision `aca5ed2` with the
`90b9c6d` harness. The original 11 tests and the subsequent overlap probe
ran separately. All 12 passed. The real encoder was Apple.NLEmbedding.sentence,
English revision 1, 512 dimensions, system tokenizer, sentence pooling,
NFC-v1. The large libraries contain synthetic listings. Relevance scores
above use only the frozen judgments.

**Cold launch missed the provisional target in all three attempts.** The
hittable Discover tile took 2,258, 2,305 and 2,273 ms after termination
with the starter library. Fresh took 2,452 ms, warm 350, 371 and 338 ms.
These upper bounds include XCTest overhead. Repeat outside XCTest on
hardware for #7, #18 and #24.

Both repository latency targets held on the simulator. At 10,000 passages
the upgraded hybrid build took nearly 62 seconds to prepare. The test
process reached 598.5 MiB. The RSS column is the cumulative high-water
mark from `getrusage`, including earlier tests and system caches. Another
simulator ran during part of the final case. Use independent physical runs
for a memory or energy comparison.

| Library | Notes | Mode | Vectors | Prepare s | Cold ms | Warm p95 ms | Checkpoint / reopen ms | Peak MiB | Rebuild s | Playback / lag ms |
| --- | ---: | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Empty | 0 | Keyword | 0 | 0.03 | 0.8 | 0.4 | 84 / 18 | 339.6 | 0.14 | 135 / 0 |
| Fresh | 1,000 | Keyword | 0 | 1.59 | 2.1 | 4.8 | 116 / 24 | 348.1 | 1.86 | 1182 / 0 |
| Fresh | 1,000 | Hybrid | 988 | 4.87 | 79.4 | 78.6 | 135 / 31 | 386.8 | 1.94 | 1231 / 0 |
| Upgrade | 1,000 | Keyword | 0 | 1.65 | 2.2 | 4.7 | 123 / 25 | 386.8 | 1.80 | 1137 / 0 |
| Upgrade | 1,000 | Hybrid | 988 | 4.80 | 77.2 | 79.3 | 137 / 30 | 390.9 | 1.91 | 1190 / 0 |
| Fresh | 5,000 | Keyword | 0 | 8.29 | 7.9 | 5.2 | 219 / 49 | 418.6 | 9.19 | 1197 / 0 |
| Fresh | 5,000 | Hybrid | 4,988 | 28.66 | 213.4 | 221.8 | 310 / 77 | 498.4 | 9.36 | 1205 / 0 |
| Upgrade | 5,000 | Keyword | 0 | 8.14 | 8.6 | 5.1 | 274 / 49 | 498.4 | 9.21 | 1134 / 0 |
| Upgrade | 5,000 | Hybrid | 4,988 | 28.36 | 231.6 | 212.5 | 326 / 80 | 519.4 | 9.02 | 1169 / 0 |
| Fresh | 10,000 | Keyword | 0 | 16.97 | 20.9 | 7.6 | 366 / 96 | 519.4 | 18.51 | 1108 / 0 |
| Fresh | 10,000 | Hybrid | 9,988 | 58.50 | 395.2 | 390.6 | 541 / 130 | 598.5 | 19.45 | 1108 / 0 |
| Upgrade | 10,000 | Keyword | 0 | 17.13 | 14.9 | 4.8 | 383 / 85 | 598.5 | 18.94 | 1103 / 0 |
| Upgrade | 10,000 | Hybrid | 9,988 | 61.91 | 428.8 | 418.3 | 614 / 149 | 598.5 | 19.84 | 1109 / 0 |

Each playback window had zero stall notifications. Across the 13 stores
the first search during rebuild took 1.0–132.2 ms. The separate overlap check
observed 988 rows across two revisions with a process peak of 313.9 MiB.
The iPad mini (A17 Pro) simulator also passed the short rebuild and
overlap cases. Its judged system-model test passed with a thread priority
warning. Investigate scheduling during the device run. Energy, audible
continuity, independent memory headroom and hardware p95 remain pending.

On iPad mini, the production `IntentPreviewTests` route opened the 90-minute
preview at accessibility text size. Cancel preserved Up Next. Editing to
45 minutes of Business showed 1:30 of local audio and 43:30 unused. The
controls wrap vertically and On this device becomes a switch. In
`PostcardShellTests` the mini player stayed visible across tabs and opened
Now Playing. The launch test also played and paused on both simulators.
These checks ran separately from the index load.

## Independent device gate

The #24 device tester must repeat the [flight test](FlightTest.md#physical-run-sheet)
on the [device matrix](Baselines.md#hardware-run-sheet-for-18), starting with
the oldest supported test iPhone. Record fresh, upgraded and empty libraries
separately. Include iOS 17, an eligible phone with Intelligence off and on,
missing assets, iOS 27 and iPad. Repeat at normal and low power, low storage,
under heat, with a poor connection, in connected strict mode and after reboot
and first unlock in Airplane Mode. Require zero new outbound starts including
preparation, query encoding and missing-model fallback. Verify saved audio,
positions, queue order and missing-file recovery after relaunch.

1. Use a signed fixture run of the same selectors and a separate production
   install. Record exact model, OS, SHA, memory headroom, power and thermal
   state, corpus sizes, provider fingerprint or fallback, and asset status.
   Measure three cold launches to a tappable show on Home with App Launch.
   Require each within **2,000 ms**. Repeat the searches at each size with
   warm-up excluded. Record visible results separately from repository times.
2. Profile with Instruments during first preparation, interrupted replacement,
   checkpoint and reopen. Repeat with matching and changed model revisions.
   Pause mid-vector batch sequence while old and new revisions coexist.
   Sample live, obsolete and staged counts with the [index checks](NotePreparation.md#measurements-for-device-review).
   Require combined usage within the budget, a hidden incomplete generation
   and baseline results until publication. Record resident peak and headroom
   for each independent process and size. Reject pressure, termination, lost
   state or a second full generation.
3. Record Energy Log or Power Profiler units over equal 60-second intervals
   for idle, playback only, preparation only and playback across a rebuild
   request. Record bytes, batches, thermal changes, elapsed time, checkpoint
   cost, audible gaps, AVPlayer stalls and clock loss. Listen to approved
   local audio throughout. Confirm active work yields between batches and
   resumes after pressure clears. A silent simulator clip cannot detect
   audible glitches or establish energy cost.
4. While preparing, compare [Search](../DesignSpike/Previews/search.png) →
   Build a 90-minute mix → Preview mix against the
   [mix reference](../DesignSpike/Previews/mix.png). Confirm the duration
   respects remaining local audio and Cancel preserves Up Next. Tap the mini
   player and check that elapsed time and pause work in
   [Now Playing](../DesignSpike/Previews/player.png). Use the
   [Postcard guide](../DesignSpike/README.md#postcard-design-system) and
   [project](../DesignSpike/RelatedPodcastsDesign.xcodeproj) for layout.
   Check large text, dark appearance, VoiceOver and Reduce Motion on both
   device families. Use production data for timings.
5. Publish sanitized results and misses even on rejection. Record named
   tester, reviewer, date, evidence, defects and reruns. Keep semantics
   disabled on any quality failure, missing evidence, playback interruption,
   unacceptable energy or memory, or budget miss. Reduce workload and rerun
   before proposing any cap. A maintainer must sign off on the supported cap
   and fallback. If an essential language or retrieval gap warrants a bundled
   Core ML candidate, first verify redistribution rights, compare on the
   identical frozen split and device matrix, and report language coverage,
   app size delta and peak memory. Require a separate reviewed dependency
   decision. No bundled encoder was evaluated or adopted here.
