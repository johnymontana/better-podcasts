# Related Podcasts · Postcard

Postcard is the interactive SwiftUI study for [Related Podcasts](../README.md). Compare the [nine listener stories](UserStories.md) with the [production screens](../Docs/Showcase/README.md). Try the first-run shelf, resume a paused episode or follow the evidence behind a recommendation.

<p>
  <img src="Previews/first-run.png" width="31%" alt="Home with initials, an empty queue and no player">
  <img src="Previews/home.png" width="31%" alt="Home with a paused Visa and two other unfinished episodes">
  <img src="Previews/discover.png" width="31%" alt="Discover linking Acquired to Hardcore History in Dark appearance">
</p>

*Postcard on iPhone 17 Pro, iOS 26.5 Simulator. The first two examples use Light. The third uses Dark. All library state and listening activity in this guide are simulated.*

## Run the prototype

Open [RelatedPodcastsDesign.xcodeproj](RelatedPodcastsDesign.xcodeproj) in Xcode 26 or later. Select **RelatedPodcastsDesign** on an iOS 17+ iPhone or iPad, then press **⌘R**. Use **⌘U** for the [walkthroughs](Walkthrough/Walkthrough.swift). See [simulator observations](Walkthrough.md) for commands, comparisons and outstanding device checks.

For membership or target changes, edit [project.yml](project.yml) and run `(cd DesignSpike && xcodegen generate)` from the repository root.

## Try the main journeys

Use **Edit Scheme → Run → Arguments** and add a pair such as `-preview first-run`. Omit the argument to open Home with a returning listener’s library. [Demo.swift](Sources/Demo.swift) selects the fixture once at launch.

| Argument | Route and design check |
| --- | --- |
| `first-run` | [Home](Previews/first-run.png) offers Acquired, Hard Fork and Radiolab with initials. Follow a show, look in Library, or use **See all** to open the full catalog in Discover. Check the empty queue and zero downloads. |
| `home` | [Continue listening](Previews/home.png) shows the paused item once and two recent unfinished episodes. Tap Resume or open Up Next. The mini and full player share the clock. |
| `discover` | [Recommended together](Previews/discover.png) opens either show. **See who recommended both** leads to [item 50877348](Previews/support.png) and reply 50880627. Below the pair, try the shelf, HN collection and topic and availability filters. |
| `show`, `thread` | Inspect [Acquired](Previews/show.png), follow it and read the [sample discussion](Previews/thread.png). The separate post reader shows local links with comment text withheld. |
| `library` | Open [Library](Previews/library.png), inspect the Island hopping playlist or open [Guests](Previews/guests.png) to compare two example Roman Mars credits. |
| `offline` | Compare [three downloads with two of three queued items ready](Previews/offline.png). Make the missing file available, then remove a file. Visit Offline again from Home or Library to check that the picker and network setting agree. |
| `mix` | Check [83 of 90 minutes](Previews/mix.png) at 1×. Exclude an episode, undo, save a new playlist or confirm a queue replacement. From `first-run`, choose Library → Build a mix → 45 minutes → Open Offline. Back keeps the draft. |
| `search` | Try [Search](Previews/search.png) with “payment” and **On this device**. Check [the first two matches](Previews/hits.png) above the mini. A [miss](Previews/miss.png) offers another search. Try **Why do people like Acquired?** with answers off, then **Visa’s network effects**. |
| `player` | In [Now Playing](Previews/player.png), adjust progress, speed, timer and output. Up Next and Transcript each take one tap. |
| `episode`, `transcript` | Open [Visa](Previews/episode.png) or its [sample transcript](Previews/transcript.png). Search for “network effects” to jump to 12:40. Remove the download and check that the text still works without a jump. |
| `settings` | Select **System**, **Light** or **Dark**. Open **Colors and typography** and About. On-device answers start off. The optional answer example links back to local evidence. |

## Postcard design system

Compare [the approved identity](../docs/design/related-podcasts/Identity.png) and [design decisions](../docs/design/related-podcasts/design.md) with the [shared style](../Shared/Identity/PostcardStyle.swift) and [art](../Shared/Identity/PostcardArt.swift). Use 20 pt compact gutters, centered reading columns and a still horizon on Home, Discover and Offline. Keep the navy masthead in both appearances.

| Role | Swift token | Light | Dark |
| --- | --- | --- | --- |
| Page and reader | `sand` | #FCF9F6 | #181414 |
| Highlighted group | `foam`, `seaGlass` | #F2EAD4 | #002B43 |
| Titles and text | `ink` | #002B43 | #FCF9F6 |
| Supporting text | `mutedInk` | #4F4E4D | #F2EAD4 |
| Link, active icon, played waveform | `lagoon` | #0A6190 | #8FE3E8 |
| Primary fill and label | `action`, `actionInk` | #002B43 and #FCF9F6 | #8FE3E8 and #002B43 |
| Verified file, with check and text | `verified` | #145439 | #90CB62 |
| Selected transcript hit | `sun`, `navy` | #FAFF00 and #002B43 | #FAFF00 and #002B43 |

**Type.** Public Sans Bold sets page titles, headings and important actions. Public Sans Regular carries descriptions and reader text. Fira Code sets elapsed time, timestamps and post numbers. The [bundled fonts and licenses](../Shared/Identity/Fonts/) travel with the study. Start at 34 pt for a page, 22 for a section, 17 for body and 13–15 for supporting text. Scale with Dynamic Type, stack the linked shows at larger sizes and keep interactive targets at least 44 pt.

**Navigation.** [The shell](Sources/CoastApp.swift) keeps Home, Discover, Library and Search in order. Each destination keeps its own path. Wide iPad adds a sidebar with Offline and Up Next shortcuts. The middle list stays visible beside the selected [detail](Previews/ipad.png). Narrow the window to collapse the sidebar and then return to tabs. Keep one mini above the bottom edge, using the system tab accessory from iOS 26 and a safe-area inset on older systems and in split view.

**Art and motion.** Home, populated Library, a nonempty mix and completed search misses can each host one still Archie. A sheet or selected detail takes precedence. Only a nonempty, fully ready selection shows [Flair on navy](Previews/ready.png). The whole image fades in once over about 0.2 seconds when the visible trip finishes. With Reduce Motion, the final frame appears immediately, the cover stays still and the [scrubber](../Shared/TideScrubber.swift) keeps its time readout without decorative movement. Art is hidden from the accessibility tree.

## Prototype boundaries

The 12 shows and their [bundled covers](Covers/) come from the [catalog](../BetterPodcasts/Resources/Catalog.json). The linked pair, contributor numbers and item relationships use the [reviewed snapshot](../Data/Discussion/2026-12-15/Review.md). The discussion examples are paraphrases. Listings, credits, transcripts, timing and answers are illustrative. Check artwork rights before distribution.

The clock, transfers, trip verification, search and optional answer use local fixtures. Relaunch resets the sample library and preserves only the appearance choice. The study has its own bundle identifier and never opens the production Relate database. See the [player guide](../Docs/PlayerGuide.md) and [release checks](../Docs/Delivery.md#evidence-and-sign-off) for real playback, storage, network and hardware requirements.
