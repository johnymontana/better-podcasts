# Implementing Related Podcasts

Start with the [player guide](PlayerGuide.md) for current behavior or the
[production comparison](Journeys.md) for the nine listener stories on iPhone
and iPad. The [six phases](#phase-1) below trace the original 37 implementation
issues to [PR #43](https://github.com/johnymontana/better-podcasts/pull/43).

## Since the first six phases

| Change | What to check now |
| --- | --- |
| [#75 · Related Podcasts](https://github.com/johnymontana/better-podcasts/pull/75) | Start on Home. Compare the [four destinations and iPad sidebar](Journeys.md) with [Postcard](../DesignSpike/Walkthrough.md). The app and schemes have new names. The installed library keeps its identity. |
| [#74 · Cold launch](https://github.com/johnymontana/better-podcasts/pull/74) | Time the first usable show on Home. Keep [simulator measurements](Baselines.md#home-launch-comparison) separate from the two-second device target. |
| [#70 · Library recovery](https://github.com/johnymontana/better-podcasts/pull/70) | [Interrupt and reopen](FlightTest.md#launch-and-resume-checks-for-18) fresh and upgraded stores. Check recordings and pending transfers after relaunch. |
| [#69 · Episode mentions](https://github.com/johnymontana/better-podcasts/pull/69) | Follow [confirmed and possible matches](PlayerGuide.md#episodes-mentioned-on-hn) from the reviewed discussion. Check that unavailable listings retain their sources. |
| [#62 · Browsing and offline use](https://github.com/johnymontana/better-podcasts/pull/62) | Browse cached listings and check [playlist readiness](MediaDownloads.md#trip-preparation) before disconnecting. |
| [#63 · Research](https://github.com/johnymontana/better-podcasts/pull/63) | The [standalone study](../HNPodcastGraph/README.md) has its own data and review process. Only the [approved snapshot](../Data/Discussion/2026-12-15/Review.md) supplies the app’s discussion. |

## Download recovery

Three follow-ups to [ADR 0038](adr/0038-transfer-recovery.md) cover **L2**.
Check the linked issues for assignments, blockers and the latest status.

- [#71](https://github.com/johnymontana/better-podcasts/issues/71) · Recover a completed recording on retry when writing its manifest failed.
- [#72](https://github.com/johnymontana/better-podcasts/issues/72) · Report the cause of a blocked retry exactly once.
- [#73](https://github.com/johnymontana/better-podcasts/issues/73) · Use the same rules to choose between staged and saved recordings across recovery paths.

## Pick up an issue

1. Check [open issues](https://github.com/johnymontana/better-podcasts/issues),
   **Blocked by**, assignments and linked PRs. An open issue may already have code
   in review. Keep **Dependencies** in sync with GitHub blockers when changing scope.
2. Read the issue’s **Design reference** and [listener stories](../DesignSpike/UserStories.md).
   Compare the [Postcard route](../DesignSpike/README.md) with the production scheme.
   Check the decision vault and propose any new contract before coding.
3. For a fix, reproduce the failure, add a focused regression test and run the
   [production checks](../AGENTS.md#build-and-verify). Reopen a temporary store to
   verify durable state. For a device check, use the run sheet for its release issue.
4. Link the issue, story IDs and governing ADRs in the PR. Include commands, counts,
   skips, evidence and remaining risks. For UI, include phone and tablet comparisons,
   larger text, dark appearance, VoiceOver and Reduce Motion. Explain differences
   from the mock. Assign missing runs to the appropriate review below.

## Phase 1

**Local library and Postcard navigation · D1, L1, L2**

- [#1](https://github.com/johnymontana/better-podcasts/issues/1) and [#2](https://github.com/johnymontana/better-podcasts/issues/2) cover [CI and service isolation](CI.md#isolated-player-tests).
  Test every request path, including transcript fetches and external links.
- [#3](https://github.com/johnymontana/better-podcasts/issues/3) covers [migration and field ownership](adr/0004-library-migration.md).
  [#4](https://github.com/johnymontana/better-podcasts/issues/4) supplies the [dated starter catalog](../StarterCatalog/README.md).
  [#5](https://github.com/johnymontana/better-podcasts/issues/5) serves local pages and [#6](https://github.com/johnymontana/better-podcasts/issues/6) refreshes them without losing listener edits.
- [#35](https://github.com/johnymontana/better-podcasts/issues/35) covers navigation. The current app uses Home, Discover, Library and Search with a sidebar on wide iPad. [#36](https://github.com/johnymontana/better-podcasts/issues/36) covers Discover and details, [#37](https://github.com/johnymontana/better-podcasts/issues/37) Library
  and playlists. [#7](https://github.com/johnymontana/better-podcasts/issues/7) measures [launch, upgrades and playback](Baselines.md).

## Phase 2

**Discussion and local search · D1, D2, D3**

- [#8](https://github.com/johnymontana/better-podcasts/issues/8) covers [discussion review](../Data/Discussion/README.md), [#9](https://github.com/johnymontana/better-podcasts/issues/9) the offline
  reader and [#10](https://github.com/johnymontana/better-podcasts/issues/10) distinct contributors who recommended both shows. [#39](https://github.com/johnymontana/better-podcasts/issues/39) covers
  topics, [#11](https://github.com/johnymontana/better-podcasts/issues/11) full-text search and [#12](https://github.com/johnymontana/better-podcasts/issues/12) [regressions and timings](DiscoveryChecks.md).
- The [December 15 catalog approval](../Data/Discussion/2026-12-15/Review.md)
  covers 318 active shows and 977 starter listings across 300 shows. The
  518 positions yield 551 post/show links, including 273 positive links.
  There are 56 confirmed and 45 possible episode associations from 59 posts.
  Of 98 targets, 92 have listings and six are source-only. No episode adds a
  show endorsement. The [Release checksums](../Data/CatalogRelease.sha256)
  pin the approved labels, explanations, public URLs and metadata for
  [#4](https://github.com/johnymontana/better-podcasts/issues/4) and [#8](https://github.com/johnymontana/better-podcasts/issues/8).
  Keep the 97 held show spans, 75 held episode clues, raw text, usernames,
  publisher episode prose, private routes and audio out of the app.
  Review new inputs separately.
  The [324-show performance fixture](../BetterPodcasts/Fixtures/BaselineFixture.swift)
  includes six synthetic stand-ins.

## Phase 3

**Offline playback and trip preparation · D2, D3, L1, L2**

- [#13](https://github.com/johnymontana/better-podcasts/issues/13) covers the persistent network policy, [#14](https://github.com/johnymontana/better-podcasts/issues/14) verified audio, [#15](https://github.com/johnymontana/better-podcasts/issues/15) confirmed
  starts and [#38](https://github.com/johnymontana/better-podcasts/issues/38) Now Playing and Up Next. [#16](https://github.com/johnymontana/better-podcasts/issues/16) covers trip pins and [#17](https://github.com/johnymontana/better-podcasts/issues/17) shared
  artwork. See [media and recovery checks](MediaDownloads.md).
- [#40](https://github.com/johnymontana/better-podcasts/issues/40) applies [manual filters](CI.md#manual-episode-filters) and verified
  eligibility to deterministic search. The [flight test](FlightTest.md) for
  [#18](https://github.com/johnymontana/better-podcasts/issues/18) checks the first release without models. Later phases can proceed against
  fixtures independently.

## Phase 4

**Ranking, indexing and mixes · D3, L1, L3**

- [#19](https://github.com/johnymontana/better-podcasts/issues/19) freezes the [search benchmark](SearchBenchmark.md). [#41](https://github.com/johnymontana/better-podcasts/issues/41) covers resumable
  [notes preparation](NotePreparation.md), [#20](https://github.com/johnymontana/better-podcasts/issues/20) optional embeddings, [#21](https://github.com/johnymontana/better-podcasts/issues/21) hybrid
  ranking and [#22](https://github.com/johnymontana/better-podcasts/issues/22) [similar episodes](CI.md#similar-episodes).
- [#23](https://github.com/johnymontana/better-podcasts/issues/23) builds a [time-limited mix](adr/0021-time-limited-mixes.md) from verified
  downloads. Search and mixes keep deterministic ranking. Both experimental
  rankers exceeded the repeat-show limit. Keep the release vector budget at zero
  pending [#24](https://github.com/johnymontana/better-podcasts/issues/24).

## Phase 5

**Transcripts, speech and guests · R1, R2, L1**

- [#25](https://github.com/johnymontana/better-podcasts/issues/25) covers publisher text and [#26](https://github.com/johnymontana/better-podcasts/issues/26) passage search and verified jumps. Text
  stays readable without audio. [#28](https://github.com/johnymontana/better-podcasts/issues/28) requires explicit episode guest credits
  across followed shows.
- [#27](https://github.com/johnymontana/better-podcasts/issues/27) provides Debug evaluation of one download on eligible iOS 26+ devices.
  Individual and bulk speech remain off for release. [#29](https://github.com/johnymontana/better-podcasts/issues/29) requires separate
  decisions for reading, guests and each speech mode.

## Phase 6

**Optional local answers and integrated review · R3, L2, L3**

- [#30](https://github.com/johnymontana/better-podcasts/issues/30) covers availability and consent, [#31](https://github.com/johnymontana/better-podcasts/issues/31) editable filters, [#32](https://github.com/johnymontana/better-podcasts/issues/32) verified
  excerpts and [#33](https://github.com/johnymontana/better-podcasts/issues/33) generation limits and cache invalidation. Answers start off.
  [#34](https://github.com/johnymontana/better-podcasts/issues/34) evaluates installed models and fallback with speech and semantics disabled.
- [#42](https://github.com/johnymontana/better-podcasts/issues/42) covers all nine journeys together, including the iOS 17 fallback. Record
  a production test, configuration and result for every story and document the
  supported combinations, including disabled features.

## Evidence and sign-off

The [current decisions](adr-vault.md#current-decisions) record engineering
agreements. Catalog approval covers distribution of a specific snapshot.
Five release reviews still require independent hardware evidence and maintainer
review. Start with **#18**. It precedes **#24**, **#29** and **#34**.
**#42** follows all three decisions, including decisions to hold a feature.

| Review | Required evidence |
| --- | --- |
| [#18](https://github.com/johnymontana/better-podcasts/issues/18) · First offline release | [Flight test](FlightTest.md#physical-run-sheet) on signed fresh installs and upgrades. Trace connected Offline mode and Airplane Mode after relaunch. Verify media controls, background transfers, recovery, accessibility, [launch](Baselines.md#hardware-run-sheet-for-18) and [keyword timings](DiscoveryChecks.md#hardware-checks-for-18). |
| [#24](https://github.com/johnymontana/better-podcasts/issues/24) · Ranking | [Device comparison](RankingEvaluation.md#independent-device-gate) using frozen requests. Record relevance, memory, energy, playback stalls and the supported index size. Retaining deterministic search is a valid decision. |
| [#29](https://github.com/johnymontana/better-podcasts/issues/29) · Transcripts and guests | [Physical procedure](TranscriptEvaluation.md#physical-procedure) for reading, guest credits, interruption, changed audio and energy per hour. Decide individual and bulk speech separately. |
| [#34](https://github.com/johnymontana/better-podcasts/issues/34) · Local answers | [Device comparison](AnswerEvaluation.md#physical-release-comparison) for source accuracy, cancellation, network activity and the fallback without models. |
| [#42](https://github.com/johnymontana/better-podcasts/issues/42) · Supported release | [All nine journeys](../DesignSpike/UserStories.md) on iPhone and iPad. Attach the [production test matrix](Journeys.md), differences from Postcard, accessibility results, updated screenshots and supported configurations. |

Include two cases flagged for verification in [PR #43](https://github.com/johnymontana/better-podcasts/pull/43).

- **[#18](https://github.com/johnymontana/better-podcasts/issues/18) · L2** — Prepare two Up Next episodes with no other pins. Start the first,
  prepare the remaining queue again and relaunch offline. Check the current file
  stays available until playback advances.
- **[#42](https://github.com/johnymontana/better-podcasts/issues/42) · D3, R1** — In More like this, search for a phrase found only in an
  unrelated saved transcript. Verify the result still requires a shared topic
  or recommendation.

Record the build SHA, device, OS, input revisions, connectivity, capabilities,
steps, expected and observed results, measurements, reviewer and dated decision.
Redact evidence and keep personal content out of artifacts. Mark unavailable runs
pending. Link defects to the affected run and repeat after fixes.
