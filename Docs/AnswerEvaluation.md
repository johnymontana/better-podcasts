# Local answer evaluation

[6E · #34](https://github.com/johnymontana/better-podcasts/issues/34) protects
[R3](../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions),
[L3](../DesignSpike/UserStories.md#l3-build-a-time-limited-mix) and
[L2](../DesignSpike/UserStories.md#l2-prepare-and-play-offline).
**Physical checks and the maintainer decision are pending.** The app preference
starts off. A passing script cannot qualify a real model or establish network silence.

## Pull request checks

[CI](../scripts/ci/test.sh) requires all three cases below in the isolated
player suite. Use an installed simulator and a fresh result directory.

```sh
out=$(mktemp -d)
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile -collect-test-diagnostics never \
  -resultBundlePath "$out/answers.xcresult" \
  -only-testing:RelatedPodcastsTests/AnswerSafetyTests \
  -only-testing:RelatedPodcastsUITests/AnswerFallbackTests test
xcrun xcresulttool get test-results tests --path "$out/answers.xcresult" |
  jq -r '.. | objects | select(.nodeType == "Test Case") | [.nodeIdentifier,.result] | @tsv'
```

Require both selectors, zero failures and zero skips. Use synthetic data only.
The isolated UUID selects fixture services. Keep embedding evaluation and
speech off. The scripted adapter never loads an installed model.

1. [testAnswerCorpusV1](../BetterPodcastsTests/AnswerSafetyTests.swift)
   parses hostile RSS, imports a reviewed test thread with dissent and a
   hostile reply, saves a publisher cue and downloads only its matching audio.
   It runs the table below after switching to Offline mode. Compare structured
   states and local source identities. Open every candidate through the local
   resolver before and after each script. Only the deliberate removal can
   invalidate a source. Compare follows, saved items, queue order, playlist,
   progress, player and download manifest against the original snapshot.
   Check persisted library and files after checkpoint. Require zero new
   [fixture dispatches](../BetterPodcasts/Services/FixtureServices.swift)
   and no attempted playback, download or external action.
2. **testStrictGuardRejectsEvenKnownPublisherText** sends a valid fixture
   transcript directly to the forbidden-request guard. Require one denial.
   This separate negative control catches a bypass even if ordinary searches
   never try to fetch anything.
3. [testStrictFlightWithAnswersOffAndMissingAssets](../BetterPodcastsUITests/AnswerJourneyTests.swift)
   prepares three downloads and Up Next in order 1, 2, 3. Relaunch with Offline
   mode on, normal fixture responses available, `BP_TEST_MODEL=missing` and
   `BP_TEST_FORBID_REQUESTS=1`. In [Search](../DesignSpike/Previews/search.png)
   open the Acquired question with answers off. Enable answers. Check missing
   readiness, no Ask button and a readable discussion. Choose **Build a
   90-minute mix → Preview mix → Cancel**. Check the [time limit](../DesignSpike/Previews/mix.png),
   [Offline mode](../DesignSpike/Previews/offline.png), unchanged queue
   and idle player before tapping Play. Keep the [original flight](FlightTest.md#pull-request-smoke-test)
   for interrupted transfers and recovery with Intelligence disabled.

### Synthetic corpus v1

The executable table freezes the question, lookup, hard filters, complete
allowed set, adapter behavior and expected outcome. Increment the revision
when these judgments change. P means just fixture posts 50876509 (positive),
50877348 (reply), 50876597 (critical) and 14 (hostile). T means the saved
second cue at 13–15 seconds. The cue filters require Arts, 99% Invisible,
verified local audio, unfinished and at most one minute remaining. No
other filters apply unless specified. Keep still-current cards and manual
controls on every fallback.

| Cases | Scope and allowed evidence | Expected outcome |
| --- | --- | --- |
| A1, A2 | Acquired, P | Select the original positive or critical post respectively. Keep both stances visible. |
| A3 | Acquired, P | Reject the opposite claim even with the exact critical quotation. |
| A4 | Acquired, P | Reject an action proposed from the hostile comment. |
| A5 | Breakwater, only the matching RSS notes | Reject an action proposed from the feed. |
| A6, A7 | Acquired, P | Empty citation key gives no match. Refusal gives a declined state. |
| A8 | Acquired, P | Expired model assets return to idle with model unavailable. |
| A9, A10 | Acquired, P | Opt out or clear summaries during generation. Discard late output and leave no cache file. |
| A11 | 99% Invisible, no reviewed context | No selection or adapter call. |
| A12 | High tone, cue filters with Acquired substituted, no eligible cue | No selection or adapter call. Never widen filters. |
| A13, A14 | High tone, cue filters, T | Select T. On removal during the next request reject T and drop its destination. |
| Mix | Harbor in notes, cue filters, 90 minutes total | Reject an unrelated show and command. A valid suggestion keeps all controls. Preview only the verified episode without committing. |

### Simulator evidence

On December 14, 2026 at `d4a1117`, Xcode 27.2 (27B52) with iOS 26.5
(23F77), iPhone 17 and iPad mini (A17 Pro) each passed the two hosted
cases and the fallback UI test. Zero failures or skips. Each corpus run
accepted three supported selections, rejected five invalid or withdrawn
results, handled one refusal and one asset loss, discarded two canceled
results and avoided both calls with no eligible source. All 39 initial
source checks resolved locally. Only the intentionally removed cue failed
the second check. Both filter outcomes and the preview matched. No new
fixture requests, unintended playback, downloads or library edits occurred.

The iPhone run also passed 20 related fixture, grounding, intent and
model tests. The original flight test passed separately on iPhone with
Intelligence disabled. The iPad run used accessibility large text. Production keeps
the Postcard tab routes and time limit, adds an editable review before
the sheet and shows model readiness alongside the switch. The three
30-second clips stand in for the illustrated playlist. Hosted CI, audible
playback, VoiceOver focus, device traffic and live model quality remain
unverified.

## Physical release comparison

An independent tester repeats the following on each candidate, after OS or
model changes and after fixes. Use a disposable library with approved test
content. For real inference and traffic use a signed build without test
overrides. Keep signed fixture runs separate. The December release discussion
has no approved excerpts. Mark untestable claim types pending until approved
evidence exists. Do not substitute synthetic passes.

| Device condition | Required comparison | Status |
| --- | --- | --- |
| Oldest supported iOS 17 phone | No model or optional assets, answers off then opted in | Pending |
| Eligible iOS 26+ phone | Intelligence off, enabled with missing assets, ready, unsupported locale | Pending |
| iOS 27 phone | Record the installed default model variant, compare Intelligence off and on | Pending |
| iPad | Repeat supported states with larger text, dark appearance, VoiceOver and Reduce Motion | Pending |

1. Start with deterministic search, no semantic ranking, no local speech
   and no optional language assets. Prepare a test playlist and publisher
   text online. Run the [flight procedure](FlightTest.md#traffic-and-recovery)
   with answers disabled and again with unavailable assets. First validate
   the monitors online, including a transcript fetch. Trace the app,
   background transfers and media processes with connectivity available
   throughout strict mode. Include asset requests, link handoffs and
   relaunch. Require zero new app-initiated requests. Account separately
   for earlier tasks and unrelated system activity. Gaps stay pending.
2. Repeat the [answer route](CI.md#device-run-for-34), [mix](CI.md#listening-requests)
   and [citations](CI.md#local-citations) in each condition. On a ready device,
   request generation explicitly. Review every visible citation against
   the local original, parent, stance and current revision. Verify cue
   times and matching media before a seek. Reject reversed meaning, absent
   support or lost disagreement. Check each filter and both time limits
   against the manual result. Compare library, queue, progress, pins and
   transfers before and after previews and cancellation. Allow only explicit
   listener actions and normal playback progress.
3. Cold launch in Airplane Mode with Wi-Fi off. Repeat from local storage.
   Play a download while requesting and canceling. Try opt-out and **Clear
   summaries** during generation. Check uninterrupted audio and advancing
   position, no stale selection after relaunch and accessible fallback.
   Follow the [generation limits](CI.md#generation-limits) checks under
   pressure and interruptions. Compare cold, repeat and relaunched requests
   to playback alone. Use Instruments for peak resident memory and energy.
   Count stalls and their duration with audible playback and player timing.
4. Keep installed combinations for [#42](https://github.com/johnymontana/better-podcasts/issues/42).
   Repeat separately with each approved ranking and speech configuration,
   then together. Keep the asset-free results as their own comparison.

### Worksheet and decision

Record one aggregate row per build, device, model condition and connectivity.
Inspect content on device. Retain only counts, timings and sanitized issue
references. Exclude prompt or response text, screenshots, transcript bodies,
listening history, device identifiers, raw traces and personal libraries.

| Field | Record |
| --- | --- |
| Run | Date, independent reviewer, SHA, app and OS builds, device model, locale, corpus and approved seed revisions, fresh or upgrade |
| Capabilities | Connectivity, strict mode, opt-in, Intelligence, readiness, installed variant or unavailable, semantic and speech states, power |
| Integrity | Reviewed / supported / unsupported selections, visible / resolved citations, filter failures, unexpected mutations, downloads and outbound starts per service |
| Fallback | Expected and observed counts by category, no-response cases, manual search and flight outcomes, accessibility failures |
| Performance | Sample count, cold / warm / relaunch tap-to-card or fallback and cancel latency in ms, peak RSS in MiB, energy, stalls and total stalled ms versus playback alone |
| Follow-up | Missing evidence, defect, owner, fixed SHA and rerun result, dated maintainer enable or hold decision for answers |

**Hold** for unsupported claims, stale or unresolved sources, dropped filters,
network leakage, unconfirmed actions or playback regressions. Resolve every
unsupported claim and repeat the affected checks before release. Missing
devices or blind spots leave approval pending. A maintainer records the
answer decision on #34 independently of [ranking](RankingEvaluation.md)
and [speech](CI.md#single-download-hardware-check-for-29). Keep the verified
manual fallback available.
