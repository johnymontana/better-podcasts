# Related Podcasts · December listener review

[GitHub milestone 8](https://github.com/johnymontana/better-podcasts/milestone/8) · [All findings](#findings-by-listener-story) · [Test record](#test-record) · [Postcard](../../DesignSpike/README.md#postcard-design-system)

**44 findings across nine listener journeys** · 10 defects and 34 improvements. Four include accessibility work. The suggested order has 10 P1, 32 P2 and two P3 items.

**Protect a prepared trip first.** In a disposable library, removing one item from a two-item queue also removed its only recording. The app still called the remaining queue available offline. On another run, Skip on the only missing item left the queue empty after relaunch. Both operations followed the existing rules. Neither action explained the loss to the traveler in advance.

The strongest part of this player is the link between a recommendation, its evidence and a local recording. The next step I recommend for on-device AI is to make eligible sources easier to find. A listener who opts in today sees a suggested question that cannot be answered from the approved discussion. A listener with a valid notes citation can reach the quote but has no direct link to its episode.

## Where to start

P1 covers lost access, incorrect results and major barriers to a core task. P2 covers recurring friction and capability gaps. P3 covers optional personalization. Labels distinguish defects from enhancements. This is the suggested delivery order. The issues have no new hard dependencies.

| Order | Outcome | First verification |
| --- | --- | --- |
| 1 | Keep trip audio and the queue predictable · [#97](https://github.com/johnymontana/better-podcasts/issues/97) [#105](https://github.com/johnymontana/better-podcasts/issues/105) [#91](https://github.com/johnymontana/better-podcasts/issues/91) [#114](https://github.com/johnymontana/better-podcasts/issues/114) [#79](https://github.com/johnymontana/better-podcasts/issues/79) | Prepare a queue, edit it offline, then relaunch. Every loss of a file or final queue entry should have been an informed choice. |
| 2 | Avoid unintended repeats and lost mix drafts · [#78](https://github.com/johnymontana/better-podcasts/issues/78) [#98](https://github.com/johnymontana/better-podcasts/issues/98) | Start playback, create a mix, wait through a progress update and confirm. Check the name, order and current item. |
| 3 | Make the first search and first listen succeed · [#77](https://github.com/johnymontana/better-podcasts/issues/77) [#83](https://github.com/johnymontana/better-podcasts/issues/83) [#81](https://github.com/johnymontana/better-podcasts/issues/81) | Type a complete title that contains “Hour”, examine three same-time listings offline and repeat at maximum text size. |
| 4 | Turn local evidence into a listening path · [#89](https://github.com/johnymontana/better-podcasts/issues/89) [#104](https://github.com/johnymontana/better-podcasts/issues/104) [#108](https://github.com/johnymontana/better-podcasts/issues/108) [#119](https://github.com/johnymontana/better-podcasts/issues/119) | Compare unsupported, off and ready states. Open a current source, inspect the episode and play only through an explicit action. |

<p>
  <a href="Screens/f-remove.png"><img src="Screens/f-remove.png" width="30%" alt="Remove from Queue with two verified downloads"></a>
  <a href="Screens/c-repeated.png"><img src="Screens/c-repeated.png" width="30%" alt="Same recording in Now playing and pending"></a>
  <a href="Screens/c-title.png"><img src="Screens/c-title.png" width="30%" alt="An exact show name becomes an ambiguous listening request"></a>
</p>

*Production scheme on iPhone 17e, Light. From left, a file kept only by the queue, the same episode scheduled twice and an exact-title search. The first two use local test recordings. The last uses the reviewed catalog.*

## What each listener encounters

These are task-based evaluations using simulated personas. No interviews or participant success rates were collected.

| Listener and task | What worked | Where the task breaks down |
| --- | --- | --- |
| New listener on a slow connection · D1 | Home is available without a sign-in or a preloaded player. Initials remain usable before artwork arrives. | A first download requires discovering several actions. Of 977 starter listings, 885 have date-based labels and none has a summary. Identical timestamps obscure the choice. [#83](https://github.com/johnymontana/better-podcasts/issues/83) [#84](https://github.com/johnymontana/better-podcasts/issues/84) [#85](https://github.com/johnymontana/better-podcasts/issues/85) |
| HN reader looking for another show · D2 | The pair links to contributors and replies. Evidence distinguishes possible matches and unavailable listings. | Repeated “Text unavailable offline” suggests the wrong remedy for withheld text. The long collection needs navigation by confidence and show. [#90](https://github.com/johnymontana/better-podcasts/issues/90) [#109](https://github.com/johnymontana/better-podcasts/issues/109) |
| Commuter looking for a topic · D3, L3 | A 45-minute request produced a draft limited to downloaded, unfinished episodes. Keyword results remain useful without a model. | One ordinary word can divert a title into request review. Similar results repeated the same show-level reason. An empty mix routes through an empty queue. [#77](https://github.com/johnymontana/better-podcasts/issues/77) [#93](https://github.com/johnymontana/better-podcasts/issues/93) [#110](https://github.com/johnymontana/better-podcasts/issues/110) [#120](https://github.com/johnymontana/better-podcasts/issues/120) |
| Returning listener editing a queue · L1 | The mini player, confirmed start and offline resume support switching tasks. | Current and pending can overlap. Manually reversing completion can still leave History populated. [#78](https://github.com/johnymontana/better-podcasts/issues/78) [#80](https://github.com/johnymontana/better-podcasts/issues/80) [#99](https://github.com/johnymontana/better-podcasts/issues/99) |
| Traveler before takeoff · L2 | The compact flight test recovered a partial transfer, verified the files and exercised a missing item without stream fallback. | Library totals can look like a trip guarantee. The screen needs clear scope, projected coverage and protection for the last offline copy. [#97](https://github.com/johnymontana/better-podcasts/issues/97) [#101](https://github.com/johnymontana/better-podcasts/issues/101) [#114](https://github.com/johnymontana/better-podcasts/issues/114) |
| Low-vision or screen-reader listener · D3, L1, L2 | Large text stacks paired shows. Timed playback exposes adjustable controls. | The Search example collides with its symbol. Played and Downloaded can form vertical stacks in History. Two file buttons expose identical names. [#81](https://github.com/johnymontana/better-podcasts/issues/81) [#82](https://github.com/johnymontana/better-podcasts/issues/82) [#96](https://github.com/johnymontana/better-podcasts/issues/96) [#100](https://github.com/johnymontana/better-podcasts/issues/100) |
| Interview researcher · R1, R2 | Timed fixture passages open without auto-playing. The reader still works without audio. Guest matches require explicit credits. | Saved documents have no Library home. Search stops at the first occurrence, and a new guest seeker sees 0 of 0. [#87](https://github.com/johnymontana/better-podcasts/issues/87) [#112](https://github.com/johnymontana/better-podcasts/issues/112) [#113](https://github.com/johnymontana/better-podcasts/issues/113) |
| Privacy-conscious local AI user · R3 | Opt-in, explicit Ask, local excerpt checks and model-free fallback are meaningful safeguards. | Availability disappears behind a green switch. The example has no eligible discussion text. Notes citations need an onward route. [#89](https://github.com/johnymontana/better-podcasts/issues/89) [#103](https://github.com/johnymontana/better-podcasts/issues/103) [#104](https://github.com/johnymontana/better-podcasts/issues/104) [#108](https://github.com/johnymontana/better-podcasts/issues/108) |
| iPad listener comparing choices · D1, L1 | Parallel list and detail panes preserve context. Rotation checks covered search, queue, trip and playlist drafts. | Unselected detail space sits unused beside a crowded list. Narrow columns still need large-type review. [#86](https://github.com/johnymontana/better-podcasts/issues/86) [#81](https://github.com/johnymontana/better-podcasts/issues/81) |

## From discovery to a playable trip

Three checks connect the individual changes. Repeat them with answers disabled and with the ready model fixture.

1. **Choose a recording.** Start offline with the [December starter catalog](../../StarterCatalog/README.md). Of 318 shows, 300 have starter listings. For 266 of those 300, every episode uses a generated date label. Across shows, 241 rows share a generated title with another row. A listener needs show, duration, publication date and the reason for a recommendation to make an informed choice. Keep missing descriptions explicit. Never manufacture a topic from the date or infer a guest from the title. [#83](https://github.com/johnymontana/better-podcasts/issues/83) [#84](https://github.com/johnymontana/better-podcasts/issues/84) [#110](https://github.com/johnymontana/better-podcasts/issues/110)
2. **Check the source.** Find a show by its exact name, then ask about a saved episode with a verified source. Compare the result with a request about a withheld comment. In both cases there should be a useful next step. Only the first can offer an answer grounded in that episode. Check that opening a citation leaves playback and Up Next untouched, including when the source becomes stale. [#77](https://github.com/johnymontana/better-podcasts/issues/77) [#89](https://github.com/johnymontana/better-podcasts/issues/89) [#90](https://github.com/johnymontana/better-podcasts/issues/90) [#104](https://github.com/johnymontana/better-podcasts/issues/104) [#108](https://github.com/johnymontana/better-podcasts/issues/108) [#119](https://github.com/johnymontana/better-podcasts/issues/119)
3. **Leave with the right audio.** Prepare a 45-minute mix that includes unfinished downloads. Compare projected minutes, verified minutes and actual remaining time at the chosen playback speed. Disconnect, remove one entry and relaunch. Account for every changed file, preserve the current position, and check the next item without making a new request. [#78](https://github.com/johnymontana/better-podcasts/issues/78) [#91](https://github.com/johnymontana/better-podcasts/issues/91) [#97](https://github.com/johnymontana/better-podcasts/issues/97) [#101](https://github.com/johnymontana/better-podcasts/issues/101) [#105](https://github.com/johnymontana/better-podcasts/issues/105) [#114](https://github.com/johnymontana/better-podcasts/issues/114) [#118](https://github.com/johnymontana/better-podcasts/issues/118)

### Searching by idea

In a fresh offline catalog the query “how Visa payments work” returned no matches. Clearing the field and entering “Visa” surfaced the Acquired episode immediately. Offer a shorter search that is known to have local results, with the original query and filters one step away. This is useful on devices without a model and during offline preparation. See [#120](https://github.com/johnymontana/better-podcasts/issues/120).

## Visual and interaction review

The navy masthead, sand and dark reading surfaces, steady horizon and consistent accent colors make the app recognizable. The initial-based shelf and empty player are appropriate for a real first launch. Postcard rehearses richer catalog content. Keep that distinction and address missing metadata explicitly.

The largest layout tradeoff appears in episode rows. Cover, disclosure, play, download and menu compete with the title and status. Moving actions below the title when space runs out keeps controls reachable. Give the selection and audio state room before adding artwork or more metadata. On iPad, measure available column width, including with the sidebar visible.

<p>
  <a href="Screens/c-largesearch.png"><img src="Screens/c-largesearch.png" width="23%" alt="Maximum-size Search suggestion overlaps its icon"></a>
  <a href="Screens/plus-4.png"><img src="Screens/plus-4.png" width="23%" alt="Status badges wrapping letter by letter in History"></a>
  <a href="Screens/t-new.png"><img src="Screens/t-new.png" width="50%" alt="New episodes in a narrow column and an empty detail pane"></a>
</p>

*Left to right, Accessibility XXXL on iPhone 17e, default text after a silent fixture completed on the same phone, and the reviewed offline catalog on iPad Pro 11-inch (M5), Dark.*

## What to preserve

- Keep network policy, local-audio filtering and saved text independent. Browsing should never silently enable requests. Preserve a failed queue item and its position until a confirmed successor or an informed removal.
- Show the scope of every recommendation. A person recommending both shows gives evidence about those shows. Episode-level topics or quotes require their own support.
- Keep local answers optional. Offer useful keyword and graph routes on every device. Bind a passage to the current source revision and enable timed playback only with matching audio. Never let generated output dispatch an action.
- Keep unfinished implementation and release decisions separate. Storage, playback or network changes need the appropriate decision record before implementation. Existing recovery work [#71](https://github.com/johnymontana/better-podcasts/issues/71) [#72](https://github.com/johnymontana/better-podcasts/issues/72) [#73](https://github.com/johnymontana/better-podcasts/issues/73) and device reviews [#18](https://github.com/johnymontana/better-podcasts/issues/18) [#24](https://github.com/johnymontana/better-podcasts/issues/24) [#29](https://github.com/johnymontana/better-podcasts/issues/29) [#34](https://github.com/johnymontana/better-podcasts/issues/34) [#42](https://github.com/johnymontana/better-podcasts/issues/42) remain in their original scope.

## Test record

**December 17–18, 2026 · Xcode 27.3 · iOS 26.5 Simulator.** The [tested revision](https://github.com/johnymontana/better-podcasts/commit/3bec313343563a8ed372b630da73d586c7a5d431) has the same source tree as [main at review time](https://github.com/johnymontana/better-podcasts/commit/2d6c8b0c7f97fbdabfe22051409407960cf9732a). The review branch adds documentation and simulator evidence only. Debug runs used the production scheme, isolated library IDs and temporary stores. The Release check used the disposable simulator’s own library. The separate design scheme supplied interaction comparisons.

| Run | Outcome and interpretation |
| --- | --- |
| Production, iPhone 17, Light | The full run finished with **457 passes, one failure and two opt-in skips**. All 339 isolated unit and integration cases passed. Of 119 isolated UI cases, 118 passed initially. The pagination test passed unchanged on a focused retry on this phone and also passed on iPhone 17e. |
| Additional production checks, iPhone 17e, Light | 41 of 41 additional tests passed, covering playback, queue recovery, keyword and related results, recommendations, transcripts and trips. Three more passed with Reduce Motion and Increase Contrast, including access to the last Search result above the mini player at maximum type. |
| Production, iPad Pro 11-inch (M5), Dark with Reduce Motion | 13 of 20 selected tests passed as written. Seven more journeys completed with temporary changes to how XCTest revealed the sidebar, scrolled the relevant pane or selected a foreground control. No production source changed. |
| Exploratory checks | Seven additional scenarios on both screen sizes plus eleven further phone scenarios. The first player-menu attempt lost its popover. Reopening from the saved state completed that check. A first search edit left a trailing word, so the repeat used Clear search to confirm the exact input. These are temporary scripted walkthroughs of the production app. |
| Release, iPad Pro 11-inch (M5), Dark | One additional walkthrough passed. The Release build had no fixture resources and all four catalog and discussion files matched the approved inputs byte for byte. [Offline mode persisted](Screens/t-releaseOffline.png). Settings and [See all](Screens/t-releaseGrid.png) agreed on 318 shows. Catalog search opened [Hello Internet](Screens/t-releaseUnknown.png) with three descending dates and an explicit unknown duration. |
| Live publishers, separate iPad run | Both opt-in tests passed. The History of Rome refreshed, downloaded, played muted from disk, sought, paused and removed its clip. The Acquired test refreshed the publisher feed, made a playlist, played and restored position on relaunch. |
| RelatedPodcastsDesign, iPad | 12 of 12 Postcard walkthroughs passed. The design study supplies simulated services. |
| Data and decisions | Verified the starter catalog, 21 discussion snapshot checks, all five release checksums and the decision vault's 38 records, 123 graph links and five indexes. |

**Reading the results.** All 460 distinct production tests recorded a pass across the full run, unchanged retry and two separate live tests. Xcode marked the original run as failed. The pagination assertion waited for Voyage 62 after a single swipe through filtered results. I could not reproduce lost data or incorrect ordering. The final Search row remained reachable with the mini player visible on both phones. XCTest repeatedly waited for animation notifications on the iPhone 17, so the scrolling test duration is unsuitable as a measure of UI latency. An assertion about a control can pass even when the layout, wording or next step is confusing. Failures in scripted navigation were investigated independently of the product findings.

- **Launch and library.** The iPhone 17 baseline measured 3,399 ms to the first tappable show on a new store. Three cold launches took 2,230, 2,250 and 2,196 ms. Warm reactivation took 172, 137 and 150 ms. These are XCTest samples while other simulators were active. Use the [dedicated timing procedure](../Baselines.md) before drawing conclusions about the two-second device target. Open, upgrade, schema recovery and playback continuity checks used disposable libraries.
- **Listening and travel.** The strict [flight test](../FlightTest.md#pull-request-smoke-test) ran on both phones and the tablet. It used silent test files, simulated interrupted transfers, a missing recording and strict request checks on relaunch. The trip and mix checks covered cancellation, reordering, loss of connectivity and saved state. On the iPad, scoping the scroll to the correct pane, revealing controls above the fixed footer and checking the foreground recording resolved navigation failures. The mix retest used larger text initially and normal text for the post-relaunch queue inspection.
- **Search, reading and AI.** Checked phrase, idea and filter routes, explicit guest credits, text without audio, timing tied to the recording, withheld comments, answer opt-in, unavailable assets, citations and fallback. Checks of model readiness, embeddings and speech used controlled fixtures or test doubles. On the [44 held-out search cases](../SearchBenchmark.md#frozen-inputs), combined ranking placed the expected results in all 14 exact-title cases, missed all 12 paraphrases and recorded zero eligibility violations. The other 18 cases tested specific filters and constraints, including five with no eligible answer. These controlled results apply to retrieval after the query reaches the ranker. The title-routing issue occurs before that step. The [semantic ranking evaluation](../RankingEvaluation.md) remains a separate decision.
- **Layout and access.** Compared compact tabs and the wide sidebar, rotated with work in progress, and inspected normal through Accessibility XXXL text, Light and Dark surfaces, Reduce Motion and accessibility names exposed to XCTest. Device, appearance and text size varied by route.
- **Evidence.** Simulator images show the reviewed catalog or isolated fixtures. Any visible queue, recordings, activity and followed shows are staged. The [in-reader Find issue](https://github.com/johnymontana/better-podcasts/issues/113) uses the existing [synthetic reader reference](../Screenshots/Transcript.png) for the same fixture. Other issues use new screenshots. Full-size images are pinned to Git commits.

**What still needs hardware.** Follow the [release run sheets](../Delivery.md#evidence-and-sign-off) for signed installs, iOS 17 and 26.0 behavior, real network traffic and Airplane Mode, power, background transfers, audio routes, Bluetooth, interruptions and lock-screen playback. Spoken VoiceOver focus and gestures, contrast, Differentiate Without Color and Stage Manager also need device checks. Installed Apple Intelligence, speech accuracy, ranking performance and thermal behavior remain unmeasured. No release sign-off is implied.

For repeat runs, use the [isolated player and separate live procedures](../CI.md#run-locally), the [production walkthroughs](../Journeys.md) and the fixture descriptions in each issue. Keep one library per case and reuse it only for that case’s relaunch.

## Findings by listener story

Each item appears once under its primary story. The [story guide](../../DesignSpike/UserStories.md) also links related stories. Open an issue for the reproduction steps, expected and actual results, screenshots, implementation suggestion and design check.

### [D1 Browse the local catalog](../../DesignSpike/UserStories.md#d1-browse-the-local-catalog)

- P1 · [#83](https://github.com/johnymontana/better-podcasts/issues/83) Make date-only starter listings useful for choosing an episode offline · [Screen](Screens/c-new.png)
- P2 · [#82](https://github.com/johnymontana/better-podcasts/issues/82) Keep the Home download status readable at maximum text size · [Screen](Screens/c-largebottom.png)
- P2 · [#84](https://github.com/johnymontana/better-podcasts/issues/84) Show one consistent publication day for generated titles and episode metadata · [Screen](Screens/t-listing.png)
- P2 · [#85](https://github.com/johnymontana/better-podcasts/issues/85) Give first-time listeners a clear path from Home to a first playable episode · [Screen](Screens/c-start.png)
- P2 · [#86](https://github.com/johnymontana/better-podcasts/issues/86) Use the empty iPad detail pane to help listeners explore Discover · [Screen](Screens/t-new.png)

### [D2 Trace recommendations to HN](../../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn)

- P2 · [#90](https://github.com/johnymontana/better-podcasts/issues/90) Explain withheld discussion text without suggesting a connectivity problem · [Screen](Screens/c-reply.png)
- P2 · [#109](https://github.com/johnymontana/better-podcasts/issues/109) Let listeners narrow Episodes mentioned on HN by show, confidence and playable audio · [Screen](Screens/extra-mentions.png)

### [D3 Search by phrase or idea](../../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea)

- P1 · [#77](https://github.com/johnymontana/better-podcasts/issues/77) Searching for “Mental Illness Happy Hour” hides the exact show behind Review filters · [Screen](Screens/c-title.png)
- P1 · [#81](https://github.com/johnymontana/better-podcasts/issues/81) Search suggestion icons overlap the question at maximum Dynamic Type · [Screen](Screens/c-largesearch.png)
- P2 · [#88](https://github.com/johnymontana/better-podcasts/issues/88) Describe the sources Search can actually use on this device · [Screen](Screens/c-search.png)
- P2 · [#107](https://github.com/johnymontana/better-podcasts/issues/107) Explain an empty On this device search when the library has no downloads · [Screen](Screens/extra-noLocal.png)
- P2 · [#110](https://github.com/johnymontana/better-podcasts/issues/110) Expand the first page of More like this beyond repeated listings from one show · [Screen](Screens/extra-similar.png)
- P2 · [#120](https://github.com/johnymontana/better-podcasts/issues/120) Offer a shorter local search when a natural-language topic has no matches · [Screen](Screens/phrase-long.png)

### [L1 Save, queue and resume](../../DesignSpike/UserStories.md#l1-save-queue-and-resume)

- P1 · [#78](https://github.com/johnymontana/better-podcasts/issues/78) Replacing Up Next with a mix queues the paused episode a second time · [Screen](Screens/c-currentmix.png)
- P1 · [#79](https://github.com/johnymontana/better-podcasts/issues/79) Distinguish the reserved Up Next queue from same-named playlists in trip selection · [Screen](Screens/c-duplicates.png)
- P1 · [#105](https://github.com/johnymontana/better-podcasts/issues/105) Make it clear that Skip on the final unavailable item empties Up Next · [Screen](Screens/extra-beforeRetry.png)
- P2 · [#80](https://github.com/johnymontana/better-podcasts/issues/80) Played episodes still display their entire duration as time left · [Screen](Screens/c-finished.png)
- P2 · [#94](https://github.com/johnymontana/better-podcasts/issues/94) Offer a sleep timer that stops at the end of the current episode · [Screen](Screens/c-timer.png)
- P2 · [#96](https://github.com/johnymontana/better-podcasts/issues/96) Prevent the Downloaded badge from splitting a single letter onto another line · [Screen](Screens/c-repeated.png)
- P2 · [#99](https://github.com/johnymontana/better-podcasts/issues/99) Undoing Mark Played leaves a never-played episode in listening History · [Screen](Screens/f-reverted.png)
- P2 · [#102](https://github.com/johnymontana/better-podcasts/issues/102) Show selection order, time and download coverage while adding playlist episodes · [Screen](Screens/f-picker.png)
- P2 · [#118](https://github.com/johnymontana/better-podcasts/issues/118) Offer listening time remaining alongside the media clock at faster speeds · [Screen](Screens/plus-faster.png)
- P3 · [#95](https://github.com/johnymontana/better-podcasts/issues/95) Save a timestamped moment separately from saving the whole episode · [Screen](Screens/c-player.png)
- P3 · [#117](https://github.com/johnymontana/better-podcasts/issues/117) Let listeners remember a playback speed per show · [Screen](Screens/plus-speed.png)

### [L2 Prepare and play offline](../../DesignSpike/UserStories.md#l2-prepare-and-play-offline)

- P1 · [#91](https://github.com/johnymontana/better-podcasts/issues/91) Show which Up Next items can play offline before the listener presses Play · [Screen](Screens/c-missing.png)
- P1 · [#97](https://github.com/johnymontana/better-podcasts/issues/97) Warn before removing a queue entry deletes the last offline copy · [Screen](Screens/f-twoready.png)
- P1 · [#114](https://github.com/johnymontana/better-podcasts/issues/114) Separate library readiness from an incomplete trip in the Offline header · [Screen](Screens/plus-3.png)
- P2 · [#92](https://github.com/johnymontana/better-podcasts/issues/92) Make persistent Offline mode visible when returning to Home · [Screen](Screens/c-start.png)
- P2 · [#100](https://github.com/johnymontana/better-podcasts/issues/100) Identify the episode in each download, cancellation and removal control · [Screen](Screens/f-twoqueue.png)
- P2 · [#101](https://github.com/johnymontana/better-podcasts/issues/101) Show projected trip listening time separately from verified time before downloading · [Screen](Screens/f-estimate.png)
- P2 · [#106](https://github.com/johnymontana/better-podcasts/issues/106) Replace the unchanged offline Retry loop with a useful recovery choice · [Screen](Screens/extra-afterRetry.png)
- P2 · [#115](https://github.com/johnymontana/better-podcasts/issues/115) Offer Wi-Fi-only trip preparation with a clear transfer policy before confirmation · [Screen](Screens/f-estimate.png)
- P2 · [#116](https://github.com/johnymontana/better-podcasts/issues/116) Add a storage review that shows reclaimable space and protects shared downloads · [Screen](Screens/extra-downloads.png)

### [L3 Build a time-limited mix](../../DesignSpike/UserStories.md#l3-build-a-time-limited-mix)

- P1 · [#98](https://github.com/johnymontana/better-podcasts/issues/98) Keep a named mix draft recoverable when playback advances during Create · [Screen](Screens/f-draft.png)
- P2 · [#93](https://github.com/johnymontana/better-podcasts/issues/93) Carry an empty mix into an actionable download plan · [Screen](Screens/c-mixempty.png)

### [R1 Read and seek in transcripts](../../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts)

- P2 · [#111](https://github.com/johnymontana/better-podcasts/issues/111) Distinguish unchecked publisher transcripts from confirmed absence · [Screen](Screens/extra-bottomDetails.png)
- P2 · [#112](https://github.com/johnymontana/better-podcasts/issues/112) Give saved transcripts a visible home in Library · [Screen](Screens/extra-textlibrary.png)
- P2 · [#113](https://github.com/johnymontana/better-podcasts/issues/113) Add Find in transcript with next and previous matches · [Screen](../Screenshots/Transcript.png)

### [R2 Verify shared guest credits](../../DesignSpike/UserStories.md#r2-verify-shared-guest-credits)

- P2 · [#87](https://github.com/johnymontana/better-podcasts/issues/87) Replace “0 of 0” in Guests with a path to eligible shows · [Screen](Screens/c-guests.png)

### [R3 Check local answers and control actions](../../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions)

- P2 · [#89](https://github.com/johnymontana/better-podcasts/issues/89) Lead first-time answer users to a question with eligible local evidence · [Screen](Screens/c-whyon.png)
- P2 · [#103](https://github.com/johnymontana/better-podcasts/issues/103) Explain what Clear summaries removes and what stays on the device · [Screen](Screens/f-settings.png)
- P2 · [#104](https://github.com/johnymontana/better-podcasts/issues/104) Let listeners open the underlying episode from a verified notes citation · [Screen](Screens/f-0.png)
- P2 · [#108](https://github.com/johnymontana/better-podcasts/issues/108) Keep model availability distinct from answer consent while searching · [Screen](Screens/extra-firstModel.png)
- P2 · [#119](https://github.com/johnymontana/better-podcasts/issues/119) Start an episode-scoped local search or question from Now Playing · [Screen](Screens/plus-playerMenu.png)
