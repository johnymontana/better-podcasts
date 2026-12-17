# Postcard simulator observations

**December 16, 2026** · Xcode 27.3 · iOS 26.5 Simulator · [Postcard](README.md) · [Listener stories](UserStories.md)

These are interaction checks of the design study. Every screenshot uses fixtures. No publisher request, file verification, persistence, inference or audio playback was needed. The clock, transfers and library are simulations.

Run the [Walkthrough](Walkthrough/Walkthrough.swift) class from the repository root. Use a separate directory for each destination.

```sh
device='iPhone 17 Pro'
out="$(mktemp -d)"
xcodebuild -project DesignSpike/RelatedPodcastsDesign.xcodeproj \
  -scheme RelatedPodcastsDesign \
  -destination "platform=iOS Simulator,name=$device,OS=26.5" \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile \
  -derivedDataPath "$out/build" -resultBundlePath "$out/study.xcresult" \
  -only-testing:RelatedPodcastsDesignUITests/Walkthrough test
```

Repeat with `device='iPad Air 11-inch (M4)'` and `device='iPad mini (A17 Pro)'`. The full class passed 11 of 11 on the phone and Air. The mini also exercised the compact boundary and Reduce Motion. Two mini taps initially landed under the inset player. The walkthrough now scrolls the playlist into view and targets the Offline column explicitly before removing a file.

## Compare the routes

Unless marked Dark these checks use Light at standard type. The preview images use iPhone 17 Pro portrait, except [the linked post](Previews/ipad.png) on iPad Air in landscape and [the ready trip](Previews/ready.png) on iPad mini in landscape.

| Story | Action and expectation | Observed in Postcard |
| --- | --- | --- |
| D1 | Open `first-run`, follow Acquired, return from Library. Expect initials and no player. | [Home](Previews/first-run.png) displayed A, H and R, **No audio downloaded** and the empty queue. Following appeared in Library. Home returned to the same show without a mini. |
| D2 | In Dark, open each linked cover, then inspect the evidence and a reply. | Both covers opened Show. The separate evidence action opened the two contributors. [Post 50877348](Previews/support.png) linked to reply 50880627. Back restored the item. The [wide view](Previews/ipad.png) kept the pair beside it. |
| D3 | Filter “payment” to On this device, open the second hit and switch destinations. In Dark, scroll “a” to A Cashless Island and rotate. | [Visa and The Price of a Swipe](Previews/hits.png) both ended above the mini in portrait. Query, scope and episode survived. The scrolled result remained visible with the search field offscreen. [No matches](Previews/miss.png) kept the query and offered Clear search. |
| L1 | Open the paused [Home](Previews/home.png), play Visa, rotate, pause, inspect Up Next and close. | One current item headed Continue listening. The player retained Pause during rotation. One mini remained after dismissal. [Now Playing](Previews/player.png) in Dark put the waveform and transport ahead of queue and reader actions. |
| L2 | Open Offline from Home, select Money moves, enable Offline mode and repeat from Library. Separately, prepare the queue with one file missing. | The selection and switch agreed. [Three downloads](Previews/offline.png) covered two of three queued items. Completion showed four total, [three of three ready](Previews/ready.png) and one Flair. Removing The Secret Lives of Beaches restored Missing audio. |
| L3 | From a fresh Library set 45 minutes, open Offline and return. From `mix`, exclude, undo, rotate at replacement and cancel before confirming once. | The 45-minute draft survived Back. The [90-minute preview](Previews/mix.png) restored 83 minutes after Undo. The alert survived rotation. The queue contained the tide episode once and excluded the ocean episode after confirmation. |
| R1 | Open Transcript in one tap from the player. Follow the Visa phrase from Search. | [The reader](Previews/transcript.png) appeared directly. The filtered sample passage at 12:40 was selectable and became the active cue. |
| R2 | In Dark open Library → Guests → Roman Mars, then the Radiolab episode and Island hopping. | [Two example credits](Previews/guests.png) appeared under distinct shows. Back restored Guest appearances and the playlist was reachable in Library. |
| R3 | Leave answers off and ask why people like Acquired. Check the local sources. | [Search](Previews/search.png) explained the fallback. The result linked to the local post, withheld-text explanation and reply. No model or action ran. |

## Width, type and motion

- The Air switched between three landscape columns and two portrait columns. The mini crossed from the wide sidebar to compact tabs and back. The same episode stayed selected. The sidebar could open Offline and Up Next in sequence, with one Back returning to Offline. Earlier testing exposed an empty layout resetting the search position. The current view keeps the leading result ID through reflow.
- The Settings walkthrough switched System → Light → Dark → System, including relaunch and the current sheet. The study uses Public Sans and Fira Code, a single navy title and real cover art or initials. The [identity sheet](../docs/design/related-podcasts/Identity.png) crops navigation and secondary actions. The study keeps both, shows the Discover shelf immediately after the linked pair and puts Offline near the top of Library.
- At `-UIPreferredContentSizeCategoryName UICTContentSizeCategoryAccessibilityXXXL`, the phone kept the masthead and Settings separate and stacked the pair. The time picker originally wrapped into fragments. Mix now stacks labels and values and scrolls its actions with the draft. Large type on iPad collapses the sidebar first. Library can omit the face to leave room for text. Long titles wrap and the shelf scrolls horizontally.
- XCTest found one spoken **Related Podcasts** title, the named mini with Visa, separate cover and source actions, a selected passage, and named trip and search controls. Sampled action frames included Resume, the mini title, Transcript, Offline, Make available offline, both covers and the evidence action. A 36 pt play surface was expanded to a 44 pt hit area. All sampled actions met 44 × 44 pt. The decorative face, dots and horizon have no separate accessible controls.
- On the phone, the recorded Flair background changed from page to navy once at completion over approximately 0.2 seconds. On the mini, with Reduce Motion reported true by UIKit, it changed in one step. The ready count and label appeared with the state change. In split view the background Home face was absent. In the mix sheet the Library face yielded to the preview.

**Remaining checks.** Physical VoiceOver speech, hardware contrast, interruptions and system playback need device review. This run covered iOS 26.5 and rotation, with no iOS 17 or 26.0 runtime and no manual Stage Manager drag. The [production release reviews](../Docs/Delivery.md#evidence-and-sign-off) remain separate.
