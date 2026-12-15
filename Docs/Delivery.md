# Implementing Better Podcasts

Start with the [current player](../README.md), [engineering rules](../AGENTS.md),
[Postcard prototype](../DesignSpike/README.md) and [listener stories](../DesignSpike/UserStories.md).
The [discovery plan](OfflineDiscovery.md) explains the proposed graph, algorithms and experiments.
The [issues](https://github.com/johnymontana/better-podcasts/issues) define the work.
Each **Dependencies** list mirrors GitHub’s **Blocked by** relationships.
Use these links to determine execution order even when a newer issue blocks an older one.

## Pick up an issue

1. Choose an unassigned open issue whose blockers have merged. Read its full description,
   comments, linked stories and milestone. Check for an existing branch or PR before starting.
   Pick [#1](https://github.com/johnymontana/better-podcasts/issues/1) for a first solo change. [#3](https://github.com/johnymontana/better-podcasts/issues/3), [#4](https://github.com/johnymontana/better-podcasts/issues/4) and [#8](https://github.com/johnymontana/better-podcasts/issues/8) can start alongside it.
2. Reproduce the starting state on the production scheme. Follow the mock route and note
   what the current app already does. Check the [decision vault](adr-vault.md) and draft any
   required ADR before implementation. Reviewers accept the decision before or with the code.
3. Deliver the smallest testable path in that issue. Include a failing case, implement the
   path and run the [production checks](../AGENTS.md#build-and-verify). Keep generated files
   in sync. Verify with a reopened temporary store whenever persistence is involved.
4. In the PR link the issue, listener stories and governing decisions. Report commands,
   counts, skipped tests, evidence and remaining risks. For UI include phone and tablet
   comparisons, large text, dark appearance, VoiceOver and reduced motion. Explain deviations.
   For a missing device, name the exact outstanding run and its release issue.

For example, to work on [#3](https://github.com/johnymontana/better-podcasts/issues/3), start with a pre-upgrade fixture from the initial schema.
Capture follows, records, queue order, player and playlists. Propose the migration decision,
interrupt the migration, reopen and repeat it, then demonstrate identical listening state.
Leave starter import and page reads to [#5](https://github.com/johnymontana/better-podcasts/issues/5).

## Phase 1

**Keep the old library usable and make the new catalog available immediately.**

- [#1](https://github.com/johnymontana/better-podcasts/issues/1) establishes CI. [#2](https://github.com/johnymontana/better-podcasts/issues/2) isolates the app, unit-test host, files and transfers. Repeat the
  [five service controls](CI.md#isolated-player-tests) when adding a request path.
- [#3](https://github.com/johnymontana/better-podcasts/issues/3) owns migration and field ownership. [#4](https://github.com/johnymontana/better-podcasts/issues/4) supplies a dated, reviewed episode seed.
  [#5](https://github.com/johnymontana/better-podcasts/issues/5) integrates both using local pages. [#6](https://github.com/johnymontana/better-podcasts/issues/6) refreshes those pages without losing edits.
- [#35](https://github.com/johnymontana/better-podcasts/issues/35) takes the production shell from Browse, Library, Playlists and Downloads to Discover,
  Library, Offline and Search. [#36](https://github.com/johnymontana/better-podcasts/issues/36) owns Discover and details. [#37](https://github.com/johnymontana/better-podcasts/issues/37) owns Library and playlists.
  Coordinate changes to shared navigation and episode actions. Preserve existing behavior
  while each screen moves. Samples and simulated services stay in the design target.
- [#7](https://github.com/johnymontana/better-podcasts/issues/7) measures the [integrated local experience](Baselines.md#measured-simulator-runs). Pass hardware procedures to [#18](https://github.com/johnymontana/better-podcasts/issues/18).

## Phase 2

**Make a recommendation traceable and searchable without models.**

- [#8](https://github.com/johnymontana/better-podcasts/issues/8) captures the discussion and reviews mappings. [#9](https://github.com/johnymontana/better-podcasts/issues/9) imports posts and evidence.
  [#10](https://github.com/johnymontana/better-podcasts/issues/10) counts distinct supporters. Mentions alone never count as endorsements.
- [#39](https://github.com/johnymontana/better-podcasts/issues/39) gives topics stable IDs and sourced links. [#11](https://github.com/johnymontana/better-podcasts/issues/11) builds full-text Search using those
  IDs and the approved text. [#12](https://github.com/johnymontana/better-podcasts/issues/12) checks new and withdrawn evidence and measures the baseline.
- For [#4](https://github.com/johnymontana/better-podcasts/issues/4) and [#8](https://github.com/johnymontana/better-podcasts/issues/8) keep capture separate from reproducible fixture validation. Check in
  versioned outputs and manifests safe to distribute. A maintainer reviews eligibility,
  stance, exceptions and distribution. A fixture can unblock development of an importer
  but cannot qualify as reviewed release data.
  The [December 15 maintainer approval](../Data/Discussion/2026-12-14/Review.md)
  and [Release checksums](../Data/CatalogRelease.sha256) cover the 318 shows,
  897 listings and 518 reviewed post/show links for #4 and #8. Keep the 60
  exceptions and all comment text out of the bundle.

## Phase 3

**Deliver the first offline release.** Complete the [flight test](OfflineDiscovery.md)
from a fresh install and an upgrade with all models unavailable.

- [#14](https://github.com/johnymontana/better-podcasts/issues/14) gives each verified file a durable revision. [#13](https://github.com/johnymontana/better-podcasts/issues/13) applies strict policy before
  restoring transfers, playback or external requests. [#15](https://github.com/johnymontana/better-podcasts/issues/15) commits playback changes only
  after confirmed starts. [#38](https://github.com/johnymontana/better-podcasts/issues/38) connects these rules to Now Playing and Up Next.
- [#16](https://github.com/johnymontana/better-podcasts/issues/16) owns the Offline dashboard and trip preparation. [#17](https://github.com/johnymontana/better-podcasts/issues/17) shares artwork with system
  media controls. [#40](https://github.com/johnymontana/better-podcasts/issues/40) owns the manual filters, verified eligibility and deterministic
  ranking that serve later search and mix work.
- [#18](https://github.com/johnymontana/better-podcasts/issues/18) collects the physical checks, including connected strict mode, relaunch in Airplane
  Mode, interruptions, accessibility, locked playback, background transfers and the
  [performance run sheet](Baselines.md#hardware-run-sheet-for-18). The first release does not depend on phases 4–6.

## Phase 4

**Keep a usable baseline while testing semantic retrieval.**

- [#19](https://github.com/johnymontana/better-podcasts/issues/19) freezes judged requests and comparison rules before tuning. [#41](https://github.com/johnymontana/better-podcasts/issues/41) owns bounded
  resumable text indexing, its foreground path and background scheduling. [#20](https://github.com/johnymontana/better-podcasts/issues/20) adds
  optional embeddings. [#21](https://github.com/johnymontana/better-podcasts/issues/21) combines independent rankings. [#22](https://github.com/johnymontana/better-podcasts/issues/22) shows their evidence.
- [#23](https://github.com/johnymontana/better-podcasts/issues/23) can deliver a time-limited mix from [#40](https://github.com/johnymontana/better-podcasts/issues/40) without a model. [#24](https://github.com/johnymontana/better-podcasts/issues/24) decides whether to
  enable semantic ranking using the same constraints, judged corpus and device budget.
  Retaining deterministic search is a valid measured outcome.

## Phase 5

**Let text, guest credits and speech work independently.**

- [#25](https://github.com/johnymontana/better-podcasts/issues/25) saves publisher text. [#26](https://github.com/johnymontana/better-podcasts/issues/26) indexes it and verifies alignment with the actual
  audio before offering a seek. [#27](https://github.com/johnymontana/better-podcasts/issues/27) adds local speech using installed language assets.
  [#28](https://github.com/johnymontana/better-podcasts/issues/28) serves verified guest credits in Library and Search.
- [#29](https://github.com/johnymontana/better-podcasts/issues/29) records publisher reading, guest, individual speech and bulk speech outcomes
  separately. Missing language assets cannot prevent playback or reading saved text.

## Phase 6

**Keep evidence available and actions under listener control.**

- [#30](https://github.com/johnymontana/better-podcasts/issues/30) owns model availability and the shared Settings preference. [#31](https://github.com/johnymontana/better-podcasts/issues/31) produces editable
  filters. [#32](https://github.com/johnymontana/better-podcasts/issues/32) verifies claims against local evidence. [#33](https://github.com/johnymontana/better-podcasts/issues/33) limits work and cache lifetime.
- [#34](https://github.com/johnymontana/better-podcasts/issues/34) evaluates answers with speech and semantics disabled as well as on eligible hardware.
  It can proceed independently of the speech decision. [#42](https://github.com/johnymontana/better-podcasts/issues/42) reviews all nine journeys
  together after the optional decisions and documents the supported combinations.

## Evidence and sign-off

Automated checks can finish an implementation issue when its manual run is explicitly
assigned to a release issue. Link the procedure and any pending evidence in the PR.
Keep [#18](https://github.com/johnymontana/better-podcasts/issues/18), [#24](https://github.com/johnymontana/better-podcasts/issues/24), [#29](https://github.com/johnymontana/better-podcasts/issues/29), [#34](https://github.com/johnymontana/better-podcasts/issues/34) and [#42](https://github.com/johnymontana/better-podcasts/issues/42) open for their required reviews. A maintainer can hold
an optional feature after evaluation and ship the tested fallback. Never mark an
unavailable run as passed.

Record the build SHA, device and OS, fixture or seed revision, connectivity, installed
capabilities, steps, expected and observed outcomes, measured values, reviewer and
remaining defects. Keep artifacts free of personal libraries, prompts and transcript text.
Re-run failed checks after fixing them.
