# Pull request checks

[CI](../.github/workflows/ci.yml) runs on every pull request and push to `main`.
Require all three check names on `main` for [issue #1](https://github.com/johnymontana/better-podcasts/issues/1).

| Check | What it covers |
| --- | --- |
| BetterPodcasts (isolated) | Requires both [isolated player jobs](#isolated-player-tests) and the design walkthroughs to pass. |
| BetterPodcastsDesign walkthroughs | The separate [Postcard walkthroughs](../DesignSpike/Walkthrough/Walkthrough.swift) cover Home, recommendations, playback, Library, Offline and Search. |
| Projects and ADRs | XcodeGen regeneration of both projects, [offline starter verification](../StarterCatalog/README.md#offline-verification) and validation of the [decision graph](adr-vault.md). |

[PR #75](https://github.com/johnymontana/better-podcasts/pull/75) renamed the
projects, schemes and test targets. Use `RelatedPodcasts` and
`RelatedPodcastsDesign` with Xcode. Keep the three GitHub status names above
when configuring branch protection. The [study check](../DesignSpike/Walkthrough.md)
runs `RelatedPodcastsDesignUITests/Walkthrough`.

The [single player job on PR #62](https://github.com/johnymontana/better-podcasts/actions/runs/49679948959/job/153028247386)
hit the 100-minute test limit before Xcode could finalize its results. The
player tests now run serially on each of two independent macOS runners.
**RelatedPodcasts (library UI)** runs the UI suites listed in
[`library_suites`](../scripts/ci/test.sh), including offline, playback, queue and episode mention journeys.
**RelatedPodcasts (core)** runs everything else, including new suites, discovery
timings and the offline search benchmark. The same list selects tests on one
runner and excludes them on the other. After a [140-minute single-runner timeout](https://github.com/johnymontana/better-podcasts/actions/runs/49705221130/job/153112079562),
each player job allows 140 minutes for testing and 10 more for setup and reporting.
Both jobs print running counts without assertion text or app output.

The design walkthroughs run on a third runner with 25 minutes for testing in a
30-minute job. Both schemes run on every change, including changes to the mock.
The mock uses fixtures for [all nine stories](../DesignSpike/UserStories.md).
Verify real playback, downloads and disconnected operation through the
[production release checks](Delivery.md#phase-3).

The isolated check also requires the [offline flight test and its forbidden
request control](FlightTest.md#pull-request-smoke-test). Keep the [physical
run sheet](FlightTest.md#physical-run-sheet) open for independent release review.
Every isolated player run must also pass the [answer safety corpus, transcript
request control and strict fallback journey](AnswerEvaluation.md#pull-request-checks).

The [launch and playback baselines](Baselines.md) measure time to the first
tappable show on Home, upgrade and playback during import. The historical
`fresh_discover`, `cold_discover` and `warm_discover` keys stay the same. The weekly workflow keeps redacted timings for
phone and tablet separately from the [hardware run sheet](Baselines.md#hardware-run-sheet-for-18).
It also archives the [#24 ranking comparison](RankingEvaluation.md) across fresh,
upgraded and empty libraries. Keep physical measurements and approval on #24.
The same job reports [#29 transcript search, playback and draft sizes](TranscriptEvaluation.md).
The isolated check requires the recovery and guest credit regressions.

## Run locally

Use a clean checkout on Apple silicon. The [macOS 26 runner](https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md)
uses Xcode 26.6 and an installed iPhone 17 simulator with iOS 26.5. Select that Xcode
with `DEVELOPER_DIR` if necessary. Have Python 3 and `jq` on your path.
No signing account, development team or provisioning profile is needed.

Run these commands from the repository root. The [installer](../scripts/ci/install-tools.sh)
downloads [XcodeGen 2.46.0](https://github.com/yonaskolb/XcodeGen/releases/tag/2.46.0)
and the [Relate 1.6.0 CLI](https://github.com/relatedb/relate/releases/tag/v1.6.0)
(`relate-darwin-arm64`), verifies their SHA-256 digests and installs them in a temporary directory.

```sh
tools=$(mktemp -d)
bash scripts/ci/install-tools.sh "$tools"
export PATH="$tools/xcodegen/bin:$tools:$PATH"
bash scripts/ci/check-projects.sh
python3 scripts/check_adrs.py

results=$(mktemp -d)
bash scripts/ci/test.sh RelatedPodcasts "$results/player"
bash scripts/ci/test.sh RelatedPodcastsDesign "$results/design"
```

The generation check uses **committed HEAD** in a temporary directory. Commit any changes
to the manifests, generated projects, shared schemes and plist before comparing.
The production test command verifies Relate 1.6.0 in `Package.resolved`, restricts SwiftPM
to the lockfile and fails on a rewrite. CI caches only `SourcePackages` by architecture,
Xcode build and lockfile hash.

The player command above runs the full suite. To reproduce the two CI jobs
separately, use fresh result directories. An optional fourth argument selects
a named iOS 26.5 simulator. Use different simulators for concurrent runs.

```sh
results=$(mktemp -d)
bash scripts/ci/test.sh RelatedPodcasts "$results/core" core
python3 scripts/ci/baselines.py "$results/core/RelatedPodcasts.xcresult" --discovery
bash scripts/ci/export-search.sh "$results/core/RelatedPodcasts.xcresult" "$results/search-baseline.json"
bash scripts/ci/test.sh RelatedPodcasts "$results/library" library
```

All isolated runs unset `TEST_RUNNER_BP_LIVE_TESTS`. The core and full runs list the skipped
`LiveMediaTests/testDownloadAndPlayLocalEpisode` and `NavigationTests/testAddLiveEpisodeToPlaylist`
separately. The [judged search baseline](SearchBenchmark.md) stays available as JSON
for 14 days. On failure, CI also keeps the job’s summary log and `.xcresult`
for three days in `<scheme>-<lane>-failure`. The log contains counts, timing,
exit status and test identifiers. If a timeout interrupts Xcode, the bundle
can be incomplete. CI skips the search export in that case. Verbose diagnostics
are disabled.
Result bundles may include test screenshots, so use isolated test data.

## Isolated player tests

[Issue #2](https://github.com/johnymontana/better-podcasts/issues/2) covers
[D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog),
[L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
In the player, Home → Acquired → Morning ferry → Save Episode → Download episode →
Add to Playlist → Library → Playlists → Play exercises the Postcard journey using individual downloads.
Trip preparation belongs to [#16](https://github.com/johnymontana/better-podcasts/issues/16).

[AppServices](../BetterPodcasts/Services/AppServices.swift) selects fixtures for the
Debug unit host automatically. UI tests pass `BP_TEST_MODE=fixtures` and a fresh
`BP_TEST_LIBRARY` UUID through `launchEnvironment`. The UUID scopes the temporary
Relate store, downloads, artwork, preferences and background session identifier in
both fixture and live modes. Reuse the UUID only when checking relaunch. A library
ID alone selects fixtures. Debug launches outside XCTest without either key retain
the normal library. Release builds exclude the controls and fixture resources.

The [fixtures](../BetterPodcasts/Fixtures/) pair two catalog entries with original
RSS and Atom samples, a generated solid-color PNG and 30 seconds of generated AAC
silence. The image and silence are free to redistribute. Feed tests inject
`.malformed`, `.offline` and `.slow(duration)` and cancel a delayed task.
Downloads copy the clip through the production container check and file move.
Playback uses a muted AVPlayer. Fixture launches never attach to a background session.

To repeat the checks after dependency resolution, run the following twice with new
result directories. The app denies outbound calls at the service boundaries. This
does not require switching off networking for Xcode or the host machine.

```sh
bash scripts/ci/test.sh RelatedPodcasts "$(mktemp -d)"
```

- [FixtureIsolationTests](../BetterPodcastsTests/FixtureIsolationTests.swift)
  expects zero blocked requests in normal operation. Its negative control supplies
  an unknown URL to the feed client, transcript client, artwork loader, background transfer, player
  and SwiftUI open action. Check for one denial each, no transfer or player item
  and a discarded link. Outside negative controls, a denial terminates the test app
  with only the service name. Keep new network paths behind the same checks.
- [NavigationTests](../BetterPodcastsUITests/NavigationTests.swift) starts clean.
  Confirm the saved episode, local file, playlist and paused elapsed time survive
  the deliberate relaunch. Only the two live tests should be skipped.

### Postcard navigation

For [#35, 1H](https://github.com/johnymontana/better-podcasts/issues/35), run both
fixture classes on an installed simulator. The live publisher case stays opt-in.

```sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -only-testing:RelatedPodcastsUITests/PostcardShellTests \
  -only-testing:RelatedPodcastsUITests/NavigationTests test
```

Compare the test attachments and the [Postcard mock](../DesignSpike/README.md#postcard-design-system)
in light and dark on both device families. Follow the [production comparison](Journeys.md)
for design references, fixtures and accessibility observations.
Compact layouts use Home, Discover, Library and Search. On wide iPad, use
the sidebar, then check that changing width preserves selection and the mini
player. Offline and Up Next are also sidebar shortcuts. See the
[offline Search checks](#offline-text-search) for grouped results.
A new install has no sample playback. To simulate a startup failure, use a
fresh fixture UUID with `BP_TEST_OPEN=mismatch,mismatch`. Tap **Try again**,
then **Copy code** after the second failure. Only `STORE` should copy.
Retry again and check that Library opens and Offline says **No audio downloaded**.

Repeat on physical iPhone and iPad for the [flight test](https://github.com/johnymontana/better-podcasts/issues/18),
including iOS 17 and 26. Record the device, OS, build, connectivity and any defects.

1. **D1** — From Home check the version and show count in Settings. Try
   System, Light and Dark, then check the same settings from Discover. Open
   See all, change sort and layout, open a show, follow it and download an episode.
2. **L1, L2** — Start that episode. Open Library → Playlists, edit a list,
   then find the file in Home → Offline and Library → Offline. In Airplane Mode check playback from that file.
3. **D3** — Search by creator. Open a result and switch tabs. Return to the
   original show, playlist, download and search result. Close Now Playing on
   Search and go back to the same query. Try the last result with the keyboard up.
4. Repeat at an accessibility text size with Reduce Motion and VoiceOver.
   Verify that a single mini player leaves the final row reachable with both the
   iOS 17 safe-area inset and iOS 26 accessory. Listen for episode and show names,
   Play or Pause and Forward 30 seconds. Confirm playback changes without a cover
   animation, and verify the paused position after relaunch. In Search and
   Offline, stop a scroll with a row partly visible at the top. Check it stays
   below status indicators and clear of tabs or the iPad sidebar.

## Discover and details

Run [1I](https://github.com/johnymontana/better-podcasts/issues/36) on iPhone and iPad.
Compare [Discover](../DesignSpike/Previews/discover.png), [show](../DesignSpike/Previews/show.png)
and [episode](../DesignSpike/Previews/episode.png) with the Postcard mock in both appearances
and at accessibility text sizes. Launch with a fresh `BP_TEST_LIBRARY` UUID,
`BP_TEST_MODE=fixtures` and `BP_TEST_FEED=offline`. Reuse the UUID across relaunches.

1. **D1** — Open Discover and choose Arts under New episodes. Clear the empty result and find Morning ferry.
   Open See all. Check both shows, including the empty 99% Invisible feed. Follow Acquired,
   retry its failed refresh and confirm the snapshot date remains visible.
2. **L1** — Save Morning ferry from its detail and choose Play Next. Return to Discover
   and mark that same episode played using the ellipsis. Check Library for the follow,
   Saved and Up Next. Relaunch, remove it from Saved and the queue, mark it unplayed and
   check both routes again. A partly played episode should offer Resume and show time left.
3. **L2** — On the episode detail check Not downloaded, download the fixture, then
   check Downloaded and remove the file. The listing stays available. Repeat on a
   disconnected device with previously downloaded audio under [#18](https://github.com/johnymontana/better-podcasts/issues/18).
4. On a Release install with the approved starter catalog in Airplane Mode, compare
   See all with the active catalog count in Settings. Page across several shows,
   check that dates descend, and find a listing with Duration unknown. With VoiceOver
   and Reduce Motion, verify that titles, controls and statuses remain reachable
   without a decorative transition. Record device, OS, snapshot date and any clipping.

For show search and ordering, run `-only-testing:RelatedPodcastsUITests/CachedBrowseTests`.
Use a fresh fixture UUID with `BP_TEST_FEED=pages`. In Acquired, enter
**beacon** in **Search episodes** before loading another page. Expect Voyage 1
Beacon. Search **voyage**, switch **Newest first** to **Oldest first**, then
tap **More episodes** twice. Save Voyage 62. Repeat in **Newest first** order
and choose **Play Last** for Voyage 63. After each edit check that page three
stays visible and the phrase and order are unchanged. Return to **Oldest first**
and pull to refresh. Expect Voyage 1 Beacon revised first.

## Offline discussion

For [2B](https://github.com/johnymontana/better-podcasts/issues/9) and
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn), run the
[production test command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/DiscussionRepositoryTests -only-testing:RelatedPodcastsUITests/ThreadNavigationTests`.
Check that both suites ran. The store tests interrupt and resume imports, check
the bundled positions, and withdraw references before and after feed refresh.

1. Start a fresh fixture library as in [Discover and details](#discover-and-details).
   Compare Acquired → From Hacker News → Read discussion with the
   [show](../DesignSpike/Previews/show.png), [thread](../DesignSpike/Previews/thread.png)
   and [episode](../DesignSpike/Previews/episode.png) on iPhone and iPad.
   Open the original post, go back and follow the first reply. The fixture
   links to **Morning ferry**. On its detail, **This episode** returns
   to the reply. Verify **Shows mentioned** leads to the matching catalog show.
2. Follow the removed comment and its surviving reply. Use Back to return to
   Acquired. With large text, dark appearance, VoiceOver and Reduce Motion,
   check that the parent, indented replies, missing content, verified episode
   and optional external action remain distinguishable. Avoid the website in
   fixture mode. Relaunch with the same UUID and repeat.
   The [synthetic evidence check](DiscoveryChecks.md#review-the-evidence)
   rejects a question about Visa at 50877348. It uses separate test data.
3. On a fresh production install in Airplane Mode, navigate to item 50876509
   from Acquired before refreshing any feeds. Check the parent 50876124
   and open reply 50877348. The [approved snapshot](../Data/Discussion/2026-12-15/Review.md)
   withholds comment text. Open the confirmed **How Visa built its payment network**
   listing and tap **This episode** to return to reply 50877348. Expect
   **Show only** on unrelated Acquired episodes with no episode reference.
   Record physical device results and outstanding issues in
   [#18](https://github.com/johnymontana/better-podcasts/issues/18).

## Shared recommendations

For [2C](https://github.com/johnymontana/better-podcasts/issues/10) and
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn), run the
[production command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/SharedRecommendationTests -only-testing:RelatedPodcastsUITests/SupporterNavigationTests`.
Require at least one test in each suite and zero failures. The store checks
cover both sides of each match, active catalog membership, mixed stances,
duplicate posts and ties at the ten-show limit.

For the [Discover pair](Journeys.md#discovery), use a fresh baseline library,
`BP_TEST_DISCUSSION=reviewed`, `BP_TEST_FORBID_REQUESTS=1` and
`-offlineMode YES`. Under **Recommended together**, check each cover, then
choose **See who recommended both**. Open item 50877348 and reply 50880627.
The steps below exercise a separate synthetic review on the show page.

1. Use a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures`,
   `BP_TEST_FEED=offline` and `BP_TEST_DISCUSSION=pair`. These
   [fixture votes](../BetterPodcasts/Fixtures/FixturePairDiscussion.json)
   are synthetic. Compare Discover → Acquired → Also recommended with
   [Postcard](../DesignSpike/Previews/show.png) on iPhone and iPad.
   Expect two people. Open Hardcore History and go back.
2. Expand **See who recommended both**. Contributor 2 has one item
   (50876509) for both shows. Contributor 3 has item 11 for Acquired
   and 12 for Hardcore History. Open each in the
   [offline reader](../DesignSpike/Previews/thread.png) and go back.
3. Relaunch with the same UUID and `BP_TEST_DISCUSSION=retracted`.
   With item 12's endorsement withdrawn, check for **1 person recommended
   both** and just the shared item. Remove `BP_TEST_DISCUSSION` and
   relaunch. The neutral mention of 99% Invisible leaves Acquired with
   no shared recommendations.
4. Check larger text, dark appearance, spoken contributor and item labels
   and Reduce Motion. Repeat in Airplane Mode for
   [#18](https://github.com/johnymontana/better-podcasts/issues/18).
   With the [December release data](../Data/Discussion/README.md), Acquired
   and Hardcore History have two shared contributors. Expect items 50876509
   and 50877348 without comment text. The reply at 50877348 links to
   Acquired’s Visa episode. The Mongol series has no individual link.

## Reviewed topics

For [2F](https://github.com/johnymontana/better-podcasts/issues/39) compare the
[Discover](../DesignSpike/Previews/discover.png) picker on iPhone and iPad at
larger text sizes and in dark appearance. Run the production command in
[AGENTS.md](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/TopicGraphTests -only-testing:RelatedPodcastsUITests/TopicFilterTests`.
Use one new `BP_TEST_LIBRARY` UUID and `BP_TEST_MODE=fixtures` for these launches.

1. **[D1](../DesignSpike/UserStories.md#d1-browse-the-local-catalog)** — Start
   with `BP_TEST_FEED=offline`. Select Business under New episodes and find
   Morning ferry. Select Arts and clear the empty result. Check Business
   in See all includes Acquired.
2. Relaunch with `BP_TEST_FEED=topics`. Choose Business again and open Acquired.
   When the publisher date appears, go back. Expect Business to remain selected
   with no matches. Clear it and choose Science to find Morning ferry.
3. Relaunch with `BP_TEST_FEED=normal`, select Science, open Acquired and pull
   down to refresh. Go back. Expect Science (unavailable), no matches and a
   working Show all episodes button. Check spoken labels and Reduce Motion
   on hardware during [#18](https://github.com/johnymontana/better-podcasts/issues/18).
4. **[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea)** — Reuse
   [FixtureTopics.xml](../BetterPodcasts/Fixtures/FixtureTopics.xml) and
   [FixtureRSS.xml](../BetterPodcasts/Fixtures/FixtureRSS.xml) for
   [#11](https://github.com/johnymontana/better-podcasts/issues/11). The same
   GUID moves from explicit `science` to inherited `business`. Unreviewed
   never becomes a selectable topic. Compare labels with the
   [Search mock](../DesignSpike/Previews/search.png) and repeat the correction in **Search → Filters → Topics**.

## On-device answers

For [6A](https://github.com/johnymontana/better-podcasts/issues/30),
[R3](../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions) and
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea), use the
[production command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/LocalModelTests -only-testing:RelatedPodcastsUITests/AnswerSettingsTests -only-testing:RelatedPodcastsUITests/AnswerFallbackTests`.
The isolated PR lane checks the unit and UI tests. The unit host injects a model to
change eligibility, Apple Intelligence, assets and language independently
of consent, simulate refusal and interruption and complete a canceled request.
It checks zero adapter access while off and zero fixture dispatches in Offline
mode. Device traffic still needs independent measurement.

The Debug test library uses an injected model even on capable devices.
In [fixture mode](#isolated-player-tests), use `BP_TEST_MODEL=delayed` for
a held selection, `refused` for a refusal, `interrupted` for an interrupted
answer, `missing` for unavailable assets or `disabled` for Apple Intelligence
off. Omitting it simulates ineligible hardware. Keep the library UUID across launches. Compare the
[Postcard reference](../DesignSpike/Previews/search.png) on phone and tablet.
In Search the switch shows readiness on a question or when turned on.
With a fresh fixture UUID and `BP_TEST_DISCUSSION=reviewed`, choose **Why do
people like Acquired?**. The December snapshot has no comment text to quote.
Verify **Read discussion** opens the same local thread with answers off,
unavailable and ready, including in Offline mode. Expect no **Ask on this
device**. For the [synthetic excerpt check](#local-citations), omit
`BP_TEST_DISCUSSION` and use another UUID.

### Device run for #34

**Pending** for [#34](https://github.com/johnymontana/better-podcasts/issues/34).
Use the [answer evaluation worksheet](AnswerEvaluation.md#physical-release-comparison)
to combine this check with listening requests, citations, generation limits and the flight test.
Use a clean device library with no test environment variables for the real
adapter. Include iOS 17, an eligible iOS 26+ phone and an iOS 27 phone with
its installed model. For generation on eligible hardware, use a build with
approved local context. If no reviewed text is available, record that gap.
Repeat on iPad and with speech and semantic features absent.

1. Enable VoiceOver and Offline mode with connectivity available. Monitor
   app-initiated traffic throughout. Open Home → Settings. Turn on
   On-device answers. Confirm VoiceOver reads the switch value separately
   from readiness. Older devices must retain search and playback.
2. On eligible devices change Apple Intelligence in system Settings, then
   return. Repeat as assets become ready and with an unsupported language.
   Expect an announced, actionable status after foregrounding, no automatic
   response and no download request. Use **Check again** after setup.
3. In Search choose **Why do people like Acquired?**. Open **Read discussion**
   before asking. Verify raw sources remain available with the preference
   off and when a question cannot be answered. In the reviewed metadata-only
   discussion, check that matching notes and saved transcripts stay visible
   without enabling **Ask on this device**. Repeat online and offline with
   the model unavailable and ready. While playing a download, ask
   with an eligible model and reviewed text. Navigate by VoiceOver. Check
   that progress, completion and refusal are spoken without moving focus off
   the current control. Check the selected text against its source.
4. Cancel, then ask again and turn the switch off mid-response. Background,
   foreground and relaunch. Confirm the other switch is off and no late
   answer appears. Re-enable without asking. Repeat after a cold launch in
   Airplane Mode. Check playlist editing, unchanged queue and uninterrupted
   playback. Repeat in dark appearance, larger text and Reduce Motion.

Record [release evidence](Delivery.md#evidence-and-sign-off) with device, OS,
model readiness, fallback and focus outcomes, outbound count (expect zero),
latency, peak memory and stalls. Omit prompts, responses and library content.
Leave the device decision open until verified. See
[ADR-0016](adr/0016-local-answers.md).

## Listening requests

For [6B](https://github.com/johnymontana/better-podcasts/issues/31),
[R3](../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions) and
[L3](../DesignSpike/UserStories.md#l3-build-a-time-limited-mix), run the
[production command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/IntentTests -only-testing:RelatedPodcastsUITests/IntentPreviewTests`.
Require both suites in isolated PR CI and zero failures. Compare the
[Search](../DesignSpike/Previews/search.png) and [mix](../DesignSpike/Previews/mix.png)
references on iPhone and iPad. Production adds editable filters before the
same Library sheet, with explicit resolution for unclear requests.

1. Follow the [local mix setup](PlayerGuide.md#time-limited-mixes) through
   Offline mode. With answers off, open Search → Build a 90-minute mix →
   Preview mix. Inspect Time limit and Topics, then cancel. Change the
   total to 45 minutes and pick Business. Preview and save as Flight.
   Reopen the same fixture library. Expect Flight in order 1, 3, 2 and
   Up Next still 1, 2, 3. The unit fixture also checks fractional progress
   after reopening, completed episodes, a missing file and an empty result.
2. Enter “45 minutes on payment networks, downloaded only, excluding finished
   episodes”. Check that the keyword phrase is payment networks, the budget
   is 45 minutes and both download and unfinished filters are set. Append
   “, 15 minutes each”. Check individual and summed remaining audio at the
   current speed. Missing audio and unknown durations cannot count.
   Repeat with “don’t include finished episodes” or “never include finished
   episodes” in place of the exclusion. Expect the same phrase and filters.
3. Try “Build a mix, 45 minutes, 90 minutes” or “45 minutes, from Unlisted”.
   The request and warning must remain visible with execution disabled.
   Edit the request or explicitly choose the displayed filters.
   In [fixture mode](#isolated-player-tests) with `BP_TEST_MODEL=refused`,
   turn on answers and tap **Suggest filters on this device** for the
   payment phrase. Verify that manual entry and cancellation still work.
4. For [#34](https://github.com/johnymontana/better-podcasts/issues/34), repeat
   [the device procedure](#device-run-for-34) using a free-text mix request.
   Compare a suggestion against reviewed show and topic names. Try opt-out,
   cancellation, Airplane Mode, VoiceOver, dark appearance, larger text and
   Reduce Motion. Check that network activity stays at zero, no generation
   starts automatically and a suggestion cannot save or replace the queue.
   Record [release evidence](Delivery.md#evidence-and-sign-off) without
   library contents. See [ADR-0025](adr/0025-search-intents.md).

## Offline text search

For [2D](https://github.com/johnymontana/better-podcasts/issues/11),
[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) and
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn), use the
[production test command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/TextSearchTests -only-testing:RelatedPodcastsUITests/SearchNavigationTests`.
Require both suites to run and zero failures. Compare the
[Search](../DesignSpike/Previews/search.png) and
[thread](../DesignSpike/Previews/thread.png) references on iPhone and iPad.

1. Use a fresh fixture library with `BP_TEST_FEED=offline`. Open Search
   during preparation. Find Acquired or Roman Mars by name. From Acquired
   open Read discussion, its first reply and the linked Morning ferry episode.
   Use Back to check that the query survives.
2. Type and immediately replace a creator’s name with **ferry**. Confirm one
   **Listing only** episode and one discussion hit. Choose **Filters → Arts →
   Done**, check the empty state, then **Clear topic**. Open the comment and
   check its parent.
   Return to Search and open the episode. Download it using the local fixture,
   relaunch the same library and verify **Audio on this device**.
3. The [store tests](../BetterPodcastsTests/TextSearchTests.swift) check a
   corrected feed, a topic override, a retired show, repeated text, cancellation,
   interrupted backfill and withdrawal before purge. When changing review data,
   publish a revision that deletes the visible comment. Verify the previous
   excerpt disappears from the open reader, its parent and the search list
   before new results arrive.
4. Repeat in dark appearance and at accessibility text sizes. With VoiceOver
   and Reduce Motion, check selected topic, result type, audio state and Back
   on disconnected hardware in [#18](https://github.com/johnymontana/better-podcasts/issues/18).
   The [December snapshot](../Data/Discussion/README.md) has no approved text.

With a fresh fixture UUID and `BP_TEST_FEED=keyword`, open Acquired and wait
for its publisher date. Search **Nvidia** and dismiss the keyboard. At default
text size both complete snippets and **Listing only** labels should fit above
the bottom controls. At larger sizes check wrapping and scrolling. Apply
**Filters → Arts → Done**, then **Clear filters**. The query should survive.

## Manual episode filters

For [3H](https://github.com/johnymontana/better-podcasts/issues/40) run the
[production command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/SearchEligibilityTests -only-testing:RelatedPodcastsUITests/ManualFilterTests`.
Require tests in both suites and zero failures. Compare the
[Search mock](../DesignSpike/Previews/search.png) on iPhone and iPad.

1. Start with fresh [fixtures](#isolated-player-tests), `BP_TEST_DISCUSSION=pair`
   and normal feeds. Open Hardcore History and download Crossing the bay.
   Relaunch the same library with `BP_TEST_FEED=offline`.
2. **[D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea)** — Select
   On this device in Discover, then in the show. Check that only the downloaded
   episode appears. Search for **crossing**, select **On this device**, then
   **Filters → History**. Open **Seed show**, type **gilbert**, choose Acquired
   and tap **Done**. Enable **Require shared recommendation**, **Unfinished only**
   and **Limit time per episode**. Check the 30-minute limit and tap **Done**.
3. **[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn)** — Check
   the time at the current speed. Expand See who recommended both and open
   item 50876509. Leave that screen open and remove the download from Offline.
   Return to Search and go back. Expect no match with the phrase and filters
   intact. Check both Discover and the show again.
4. **[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline)** — Repeat
   with a new library, enabling Offline mode before relaunch. Leave normal feeds
   available and set `BP_TEST_REQUEST_COUNTS=1`. From the miss choose Search all
   results and open the listing, notes and discussion. Choose **Download
   options → Stay offline**. Expect no stream or transfer and Offline mode
   still enabled. Reopen Filters and check
   zero fixture dispatches and blocked attempts. Repeat on connected and
   disconnected hardware with network measurement, large text, dark appearance,
   VoiceOver and Reduce Motion in [#18](https://github.com/johnymontana/better-podcasts/issues/18).

### Eligibility corpus v1

The [synthetic corpus](../BetterPodcastsTests/SearchEligibilityTests.swift)
uses [the pair](#shared-recommendations) with item 12 retracted. The same-post
supporter remains. Item 11 also criticizes 99% Invisible. Episode rows have
a stable ID, show ID, title, notes, duration in seconds, elapsed seconds,
finished flag and file state. Only `a-stale` has its verified clip deleted.
Only `b-finished` is complete. Only `c-critic` belongs to 99% Invisible. All
others belong to Hardcore History. Durations are 180 seconds except for
`d-unknown` (zero). Only `e-partial` and `f-partial` have 60 seconds elapsed.

For [#19](https://github.com/johnymontana/better-podcasts/issues/19), reuse
`SearchRepository.ranked(_:mode:library:downloads:limit:)` under
[ADR-0015](adr/0015-episode-eligibility.md). Record the query, topic IDs,
seed ID, required shared endorsement, unfinished flag, per-episode minutes,
local scope, speed and expected eligible IDs independently. With **ferry**,
History and Arts, required Acquired endorsement, unfinished verified downloads
and one minute each, expect no IDs at 1× and both partials at 2×. Keyword orders
by text score, graph by distinct shared authors and combined by author count
then text score. All break ties by ascending ID. These are eligibility checks.
The [judged search benchmark](SearchBenchmark.md) extends these cases with
independent grades, the frozen decision rule and measured scores for #24.

For [2E · #12](https://github.com/johnymontana/better-podcasts/issues/12), see the
[offline discovery checks](DiscoveryChecks.md) for the golden revisions, per-PR
assertions, large-text journey and keyword p95 measurements. The
[hardware checks](DiscoveryChecks.md#hardware-checks-for-18) remain with #18.

## Similar episodes

For [4D · #22](https://github.com/johnymontana/better-podcasts/issues/22), run
the [production command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/SimilarEpisodeTests -only-testing:RelatedPodcastsUITests/SimilarityJourneyTests`.
Require a nonzero count for each and no failures. The isolated PR lane checks
the UI journeys. Compare [Postcard](../DesignSpike/README.md#postcard-design-system)
with `-preview episode` on iPhone and iPad. Production opens the suggestions
on a separate screen to make room for the [Search filters](#manual-episode-filters).
[ADR-0026](adr/0026-similar-episodes.md) describes the local evidence.

1. Start with fresh [fixtures](#isolated-player-tests), `BP_TEST_DISCUSSION=pair`,
   `BP_TEST_MODEL=disabled` and normal feeds. Download Crossing the bay from
   Hardcore History. Enable Offline mode and relaunch the same library with
   `BP_TEST_FEED=offline`, `BP_TEST_FORBID_STREAMING=1` and `BP_TEST_REQUEST_COUNTS=1`.
2. For [D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea), open
   Morning ferry → More like this. Enter **crossing** and choose **On this device**.
   In **Filters** select History, require shared recommendations with Acquired
   and enable **Unfinished only**. Tap **Done**. Check the two supporters. Open item 50876509 and
   return. Expect the same restrictions, phrase and download.
3. For [L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline), play
   and pause the result. Remove the file in Offline. Return to the suggestions
   and verify the empty state. Choose Search all results. Confirm Listing only,
   no playback, Offline mode still enabled and zero fixture requests in Filters.
4. Repeat from the episode’s ellipsis at accessibility large with dark appearance,
   VoiceOver and Reduce Motion. Check the reason, download status and Play label.
   For a topic example, launch a fresh baseline library with
   `BP_TEST_MODE=baseline` and `BP_TEST_FEED=offline`. Open Acquired’s first local
   episode and expand Shared topic. Expect Business and show-level evidence.
   Verify actual disconnection and spoken labels on hardware for
   [#18](https://github.com/johnymontana/better-podcasts/issues/18). Semantic
   ranking stays in evaluation for [#24](https://github.com/johnymontana/better-podcasts/issues/24).

For a transcript outside that scope, use a fresh fixture UUID with
`BP_TEST_FEED=transcripts`. Download **99% Invisible → Who Owns the Ocean?**,
save the English text and turn on Offline mode. Relaunch the same library
with `BP_TEST_FEED=offline` and `BP_TEST_FORBID_STREAMING=1`. In **Morning
ferry → More like this**, search **high harbor tone**. Check that neither
**On this device** nor **Search all results** shows the unrelated transcript.
**Search whole library** opens a new search. Open the passage, check the
highlight at 0:13 and no autoplay, then use Back twice to verify the original
phrase and filters. See [transcript checks](#transcript-search-and-playback).

## Verified guests

For [5D](https://github.com/johnymontana/better-podcasts/issues/28) and
[R2](../DesignSpike/UserStories.md#r2-verify-shared-guest-credits), run the
[production command](../AGENTS.md#build-and-verify) on iPhone and iPad with
`-only-testing:RelatedPodcastsTests/GuestCreditTests -only-testing:RelatedPodcastsUITests/GuestJourneyTests`.
Require nonzero counts for both suites and zero failures. The
[graph tests](../BetterPodcastsTests/GuestCreditTests.swift) reopen temporary
libraries, compare profile aliases and namesakes, deduplicate credits, exclude
host and channel roles, then check corrections and removals under the same GUID.

1. Use a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures` and
   `BP_TEST_FEED=guests`. Open and follow Acquired and 99% Invisible. Wait for
   Morning ferry and Crossing the bay. Turn on Offline mode. Relaunch the
   same library with `BP_TEST_FEED=offline`.
2. In **Library → Guests**, check coverage of two cached episodes. Choose
   Ari West and open Morning ferry. In **Search**, check the spotlight and
   search for Ari West. Confirm the same two show links, guest labels and
   publisher profile, then open Crossing the bay. Unfollow 99% Invisible
   via the linked show. Check both tabs again. The shared guest disappears
   and one cached episode has a verified credit.
3. Start with a new fixture UUID and the normal feed. Follow the same shows.
   Confirm zero verified credits and no spotlight. Searching for Roman Mars
   can find a creator but must never show the prototype guest.
4. Compare [Library](../DesignSpike/Previews/library.png) and
   [Search](../DesignSpike/Previews/search.png) at large text sizes and in
   dark appearance. Repeat offline on hardware with VoiceOver and Reduce
   Motion, listening for the role, show count and linked episode titles.
   Record guest results separately in [#29](https://github.com/johnymontana/better-podcasts/issues/29).

## Publisher transcripts

For [5A, #25](https://github.com/johnymontana/better-podcasts/issues/25),
check [R1](../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts)
and [L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
Use the [app test command](../AGENTS.md#build-and-verify) on iPhone and iPad
with both selectors, `-only-testing:RelatedPodcastsTests/TranscriptRepositoryTests`
and `-only-testing:RelatedPodcastsUITests/TranscriptReaderTests`. Require at
least one pass per class and zero failures. These run in the isolated CI target.

1. Start with a new `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures` and
   `BP_TEST_FEED=transcripts`. Open Discover → 99% Invisible →
   Who Owns the Ocean? → Save text for offline reading. Confirm that audio
   still says **Not downloaded**. For a transfer failure start a fresh library
   with `BP_TEST_TRANSCRIPT=fail-once`, then tap **Retry**.
2. Turn on Offline mode. Relaunch with the same UUID and `BP_TEST_FEED=offline`.
   Open the episode and **Read transcript**. Compare the cover, serif title,
   source, language, saved state, muted noninteractive times and body spacing
   with the [Postcard reader](../DesignSpike/Previews/transcript.png).
   Check dark appearance, accessibility text sizes, Reduce Motion and spoken
   labels for time and text. Confirm **Remove saved text → Remove text**.
   Reopen the episode and check the fallback notes.
3. On a fresh library save English, download the fixture and play it. Open
   Now Playing → Transcript. Replace with French. Reopen offline to check
   the selected language. Delete text and confirm the same local file,
   position and playlist membership. Test interrupted and oversized writes
   in the temporary store. Inspect only test outcomes and synthetic captures.

The original synthetic AAC has 440 Hz at 4–6 s and 880 Hz at 13–15 s.
`FixtureAd.m4a` inserts a 660 Hz tone at 2–5 s and delays both cues by
three seconds. Both have 30 s at 16 kHz, the same byte count and enclosure.
The original has an empty M4A padding box. Redownload with `BP_TEST_AUDIO=ad`
to get the variant. Only the original and the English WebVTT have a reviewed
digest pair in [FixtureServices](../BetterPodcasts/Services/FixtureServices.swift).
The French track remains readable without alignment evidence.

## Transcript search and playback

For [5B, #26](https://github.com/johnymontana/better-podcasts/issues/26),
check [R1](../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts)
and [D3](../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) against
[ADR-0027](adr/0027-transcript-passages.md). Add
`-only-testing:RelatedPodcastsTests/PassageSearchTests` and
`-only-testing:RelatedPodcastsUITests/TranscriptSeekTests` to the
[production command](../AGENTS.md#build-and-verify) on both device families.
Require passes in both classes and zero failures. The isolated pull request
suite includes these tests. The temporary stores cover Unicode offsets,
overlap, repeated ads, index capacity, compatible and disabled vectors,
replacement, removal on reopen and the actual playback clock within one second.

1. In [Postcard](../DesignSpike/README.md), use `-preview search` and
   open Visa’s network effects at 12:40. Compare
   [Search](../DesignSpike/Previews/search.png) and the
   [reader](../DesignSpike/Previews/transcript.png) with the app’s local
   tone fixture. Keep the typography, tint, highlighted words and spoken
   time labels legible with larger text, dark appearance and Reduce Motion.
2. Follow the [publisher fixture setup](#publisher-transcripts) with
   `BP_TEST_FORBID_STREAMING=1`. Save English. Search for **high harbor tone**.
   Check the transcript hit without audio, then **On this device** should
   hide it. Check **All results**, the highlight and reading-only text.
3. Download the episode and choose **Play Last**. Switch on Offline mode
   and relaunch. Open the result and tap **0:13**. Confirm the high tone,
   then **Now Playing → Transcript → 0:04** and confirm the low tone.
   Repeat after replacing English with French. **Son grave** stays readable
   and has no play control. Remove text, relaunch and repeat the search.
4. Start again with English queued and downloaded. Search, then remove
   the download in Offline before tapping the result. Confirm the reader
   has no play button or streaming fallback and Up Next retains the item.
   Repeat after redownloading the [shifted variant](#publisher-transcripts)
   at the same URL. Verify the dynamic ad explanation and no play control,
   even though **On this device** still finds the local episode.

Keep [#29](https://github.com/johnymontana/better-podcasts/issues/29) open
for real publisher coverage, connected request measurement, low storage,
protection after reboot, actual VoiceOver and disconnected hardware runs on
both device families. Record the build, device, OS, connectivity and outcome.
Keep publisher text and listening history out of evidence.

## Local speech

For [5C, #27](https://github.com/johnymontana/better-podcasts/issues/27), check
[R1](../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline) against
[ADR-0028](adr/0028-local-speech.md). Run the
[app command](../AGENTS.md#build-and-verify) with
`-only-testing:RelatedPodcastsTests/SpeechJobTests` and
`-only-testing:RelatedPodcastsUITests/SpeechJourneyTests`. Require a positive
pass count for each class and zero failures. Both run in isolated pull request
CI. The fake provider emits provisional, final and repeated results, simulates
expiration, cancellation and locale loss, and never downloads system assets.
The tests also exercise PCM seeking on iOS 26+, the provider-free fallback,
changed audio, publication limits, timed search and offline playback.

In [Postcard](../DesignSpike/README.md), start at `-preview offline` and open
On this device → Venice and the Sea → Transcript. In a fresh Debug fixture
library use `BP_TEST_SPEECH=missing`. Download Morning ferry from Acquired.
Install the fixture language in Offline, turn on Offline mode, then open the
same route with Morning ferry. Check the teal action, readable progress,
Cancel and Resume transcription. Search for **second beacon** and check
the local transcription label. Compare the [reader](../DesignSpike/Previews/transcript.png)
and [Offline](../DesignSpike/Previews/offline.png) on phone and tablet with
larger text, dark appearance, VoiceOver and Reduce Motion. The fixture
simulates recognition even on unsupported hardware.

### Single-download hardware check for #29

Both individual and bulk offers remain off pending independent
[#29](https://github.com/johnymontana/better-podcasts/issues/29) decisions.
Use the [comparison runs and measurement sheet](TranscriptEvaluation.md#physical-procedure)
with a dedicated test library and licensed speech. Never include audio,
transcript text, listening history or personal identifiers in logs or captures.

1. On iOS 17, check playback, notes, chapters and saved publisher text without
   the speech controls. On eligible iOS 26+ hardware run the Debug app with
   `BP_EVALUATE_SPEECH=1` and no fixture flags. Switch off Apple Intelligence.
   Choose a supported device locale without installed assets. Download one
   spoken episode without a publisher track and queue it. Record the audio
   revision, duration, playback position and queue count without titles.
2. While connected to Wi-Fi open Offline → Prepare for a trip → Install
   language. Verify the explicit install and Ready offline indication.
   Turn on Offline mode and disconnect Wi-Fi and cellular. Monitor requests
   for the app and speech service. Open On this device → episode → Transcript
   → Transcribe on this device. Check progress. Background the app after a
   final span and terminate it. Relaunch disconnected after first unlock.
3. Choose Resume transcription. Check that progress starts at the last
   completed time. Cancel, confirm the queue and place, then resume to
   completion. Check the local label, one copy of each boundary and no
   provisional text. Search a phrase near the boundary and play the timed
   result. Require the correct local position and zero network requests.
   Repeat with a replacement recording. Old text stays readable without
   stale playback controls.
4. Have the system remove the language asset on the test device. Verify
   AssetInventory no longer reports installed. If removal cannot be confirmed,
   leave this case pending. Verify reading and playback offline. Remove only
   the saved transcript and confirm no transcription or automatic installation
   starts. Repeat the missing-asset check after interrupting a fresh job.
5. Record build, OS, device, locale, power and thermal state, storage,
   connectivity, asset status, reviewer, expected and observed outcomes
   and defects. Compare playback alone with speech preparation, including
   its pause during playback. Record elapsed and battery cost per audio hour,
   peak memory, temporary and final disk use, search latency and stalls.
   Repeat under low power and storage pressure. Keep hardware results separate
   from simulator checks and record independent individual and bulk decisions.

## Live publishers

Run **Actions → Live publishers → Run workflow** on the revision to check.
The [manual job](../.github/workflows/live.yml) runs the two opt-in tests with
muted playback and a 20-minute limit. One [hosted run](https://github.com/johnymontana/better-podcasts/actions/runs/49441395834/job/152191464534)
used 14 minutes 55 seconds of the former 15-minute budget. The extra time
allows for simulator startup and reporting. When the playlist test fails,
`navigationFailureLines` lists the available line numbers in `NavigationTests.swift`.
The diagnostic omits paths and assertion text and cannot change the test result.
The workflow has no push or pull request trigger.
Keep **Publisher download and playback** outside branch protection. When switching
required checks, replace the former network-dependent UI check with **BetterPodcasts
(isolated)**.

1. Leave **Simulate an unavailable History of Rome feed** off. Expect a real
   clip download, playback and seek, plus an Acquired playlist, playback and relaunch.
   Check that both tests ran and neither skipped. For an unavailable publisher or
   changed feed, record the source and retry. Investigate local failures against
   the same revision’s isolated run.
2. Repeat with **Simulate an unavailable History of Rome feed** on. The unit test
   injects a connection failure before contacting that publisher. Acquired remains
   live. Expect the manual job to fail with **Publisher unavailable or source changed**.
   Verify the isolated check stays green and record both run URLs and the SHA.

For a local live run, use the command below. Add `TEST_RUNNER_BP_FAIL_PUBLISHER=1`
to repeat the failure control. Real publisher connectivity is required.

```sh
TEST_RUNNER_BP_LIVE_TESTS=1 bash scripts/ci/test.sh RelatedPodcasts "$(mktemp -d)" live
```

## Hosted rehearsal

Use a disposable pull request and record its SHA, runner image, Xcode build, simulator,
cache result, counts, skips and elapsed time for each run.

1. Start with a cache miss. If a cache already exists, temporarily add a unique suffix
   to the cache key on the rehearsal branch. Check all three required results and the two live skips in core.
2. Re-run the same commit. Confirm a cache hit and compare counts and timings.
3. Add `XCTFail("CI rehearsal")` to `FeedClientTests.testRSS()`. Confirm the core job and
   the combined isolated check fail while the library UI and design jobs pass.
   Inspect the failure log and result bundle, then revert the change.
4. Change the `REFERENCES` target in [ADR-0003](adr/0003-on-device-library.md)
   to `[[adr/9999-missing]]`. Confirm **Check ADR vault** fails in **Projects and ADRs**.
   Restore the reference.
5. Restore the cache key if changed and confirm all checks pass before merge.

## Local citations

For [6C](https://github.com/johnymontana/better-podcasts/issues/32),
[R3](../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions),
[D2](../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) and
[R1](../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts), add
`-only-testing:RelatedPodcastsTests/GroundedAnswerTests -only-testing:RelatedPodcastsUITests/CitationJourneyTests`
to the [production command](../AGENTS.md#build-and-verify). Require passes in
both suites. The isolated PR lane injects unknown and reused keys, a changed
quote, opposite opinions, a reversed claim with a valid key and quote, an
instruction to edit Up Next, a withdrawn comment and a transcript removed
during generation. Check that unsupported claims disappear, the library is
unchanged and the remaining sources open. See [ADR-0029](adr/0029-answer-citations.md).

1. On phone and tablet use an [isolated library](#isolated-player-tests) with
   `BP_TEST_MODEL=extract`. In Offline mode open Search → **Why do people like
   Acquired?**. With answers off check both source cards. Turn answers on,
   tap **Ask on this device**, then open the selected reply and its parent.
   Verify the [discussion](../DesignSpike/Previews/thread.png) uses the local
   contributor and reviewed stance. Repeat with `BP_TEST_MODEL=refused` and
   confirm the limitation, working links and ordinary recommendation reasons.
2. Follow the [publisher fixture setup](#publisher-transcripts) with the same
   model. Save English text and download **Who Owns the Ocean?**. Relaunch
   offline with `BP_TEST_FORBID_REQUESTS=1` and `BP_TEST_FORBID_STREAMING=1`.
   Ask “Where do they discuss high harbor tone?” and inspect the selected
   0:13–0:15 passage. The [Postcard reader](../DesignSpike/Previews/transcript.png)
   uses an illustrative Visa passage at 12:40. Here only a separate tap can
   start the verified recording. Remove audio and repeat. The text and timing
   must remain readable without play controls. Remove saved text from the
   reader. Return to Search and check the old card is absent.
3. Try “Where do they discuss navigation tones?” without audio. Open the
   cited notes, then enable **On this device** and verify they no longer
   qualify. Check wrapping, dark appearance, Reduce Motion and spoken
   attribution at accessibility sizes. No source should open an external
   link or fetch artwork.

Repeat the [device run for #34](#device-run-for-34) with approved local
evidence, real generation and traffic monitoring, including a connected
device with Offline mode off. Check exact wording, disagreement, refusal,
withdrawal and verified audio separately. Record counts and outcomes without
saving prompts or transcript text.

## Generation limits

For [6D](https://github.com/johnymontana/better-podcasts/issues/33),
[R3](../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions)
and [L1](../DesignSpike/UserStories.md#l1-save-queue-and-resume), add
`-only-testing:RelatedPodcastsTests/GenerationBudgetTests` and
`-only-testing:RelatedPodcastsUITests/AnswerSettingsTests/testRepeatSummaryAndClearDuringLocalPlayback`
to the [production command](../AGENTS.md#build-and-verify). Require at least
one pass per selector and zero failures. Isolated PR CI requires the six
budget cases and the playback test. See [ADR-0030](adr/0030-summary-cache.md).

- A counted fake selects a reviewed post from an isolated library. Reopen
  its backup-excluded index, repeat, and expect one inference in total.
  Change another post, a source ID or revision, model variant, OS build,
  locale or prompt version. Each change needs a fresh selection. Reject
  withdrawn sources and unverified output. Check that custom questions and
  mix suggestions never enter the file. The oldest entries leave first
  at 64 KiB. Tests use a smaller limit. Under 64 MiB free or after a
  storage failure, discard the index. Verify pinned audio, listening
  position, playlists and Up Next before and after clearing.
- Count prompt, instructions and schema on supported systems. Leave 64
  tokens for framing and reserve 280 tokens for an answer or 150 for
  filters. Older systems count UTF-8 prompt bytes against 4,096 tokens
  with 1,024 reserved for instructions and schema. Simulate two overflows.
  Expect one retry with half the excerpts, fresh keys and no third call.
  Single excerpts and filter requests cannot shrink safely. Use the test
  clock to expire either path at 15 seconds. Return a delayed selection
  after cancellation, a newer request, opt-out, memory warning or clearing.
  Verify no stale result or cache file appears.
- In a fresh [fixture library](#isolated-player-tests) with
  `BP_TEST_MODEL=extract`, download **Morning ferry** and play in Offline
  mode. Open [Search](../DesignSpike/Previews/search.png) → **Why do people
  like Acquired?**. Enable answers, ask twice and check both source links.
  Open the mini player → [Now Playing](../DesignSpike/Previews/player.png).
  Expect elapsed time to advance. Open Home → Settings → **Clear
  summaries** and check the status. Repeat on phone and tablet in dark
  appearance with larger type, VoiceOver and Reduce Motion.

For [#34](https://github.com/johnymontana/better-podcasts/issues/34), extend
the [device run](#device-run-for-34) on eligible hardware using approved
local evidence. Clear summaries before a cold run. Time tap to verified card
again with a warm cache, then after relaunch. Record latency, peak resident
memory, energy, stalled playback time, cancellation latency and whether the
download resumes after an interruption. Repeat in Low Power Mode, at low
storage, under memory pressure and with a call or route change. Keep
source cards and manual filters usable throughout. Report counts, timings
and failure categories only. Omit prompts, excerpts and listening history.
Hardware measurements remain pending.
