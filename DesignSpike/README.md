# Better Podcasts · Postcard

An interactive SwiftUI design study for iPhone and iPad. Follow the [nine listener stories](UserStories.md) from the first recommendation to a playlist ready for a flight.

<p>
  <img src="Previews/home.png" width="31%" alt="Discover with the coastal masthead and the Ask HN show shelf">
  <img src="Previews/player.png" width="31%" alt="Now Playing with a waveform and transcript controls">
  <img src="Previews/offline.png" width="31%" alt="Offline with a partially prepared queue">
</p>

Open a [show](Previews/show.png) to see its [source thread](Previews/thread.png), or follow an [episode](Previews/episode.png) into its [transcript](Previews/transcript.png). Explore the [library](Previews/library.png), [mix preview](Previews/mix.png) and [search](Previews/search.png).

## Run the prototype

Open [BetterPodcastsDesign.xcodeproj](BetterPodcastsDesign.xcodeproj) in Xcode 26 or later. Select the **BetterPodcastsDesign** scheme, choose an iOS 17+ simulator and press **⌘R**. The design app has its own bundle ID and can sit beside the production player.

Use **⌘U** on an iPhone simulator to run the [UI walkthroughs](Walkthrough/Walkthrough.swift) for show details and the player, mix creation and offline mode, and transcript search.

To regenerate the design project after changing file membership or build settings, run these commands from the repository root.

```sh
cd DesignSpike
xcodegen generate
open BetterPodcastsDesign.xcodeproj
```

## Try the main journeys

| Start | What to try | What to look for |
|---|---|---|
| Discover | Open Acquired and read its Hacker News discussion. | Can you tell why Hardcore History appears alongside it? |
| Mini player | Open Visa, play, scrub, change speed and inspect Up Next. | Does your listening position stay visible as you move between screens? |
| Library | Choose **Build a mix**, set 90 minutes and select topics. Cancel the first preview. | The estimate uses remaining time at your playback speed. Replacing Up Next requires confirmation. |
| Offline | Compare the ready count with the queue. Start preparation, interrupt it, then enable **Offline mode**. | A missing file should have a recovery path. A saved transcript can still be readable without audio. |
| Search | Try **Visa’s network effects**, then the 12:40 passage. Open the Roman Mars spotlight. | Audio availability governs seeking. The guest view links to example episode credits. |
| Settings | Switch off **On-device answers** and repeat **Why do people like Acquired?** in Search. | Supporting material remains navigable without a generated answer. |

For direct entry, add a launch argument such as `-preview mix` under **Edit Scheme → Run → Arguments**. Omit it to start on Discover. [CoastApp.swift](Sources/CoastApp.swift) defines the destinations.

| Argument value | Destination |
|---|---|
| `library`, `offline`, `search` | Corresponding tab |
| `player`, `mix` | Now Playing or mix builder sheet |
| `show`, `thread` | Acquired or its discussion |
| `episode`, `transcript` | Visa or its transcript |

## Postcard design system

The horizon, sailboat and palm fronds set the scene. Keep detailed illustrations in broad, quiet spaces. Leave the episode lists, transport controls and reading surfaces clear. Inspect swatches in **Settings → Colors and typography** and change the simulator's appearance to compare both palettes.

| Name | Swift token | Light | Dark | Role |
|---|---|---|---|---|
| Sand | `sand` | `#FFFAF0` | `#0A2229` | Page background |
| Foam | `foam` | `#FFFFFF` | `#16343B` | Raised surfaces |
| Deep sea | `ink` | `#092F38` | `#FFF7E7` | Primary text and icons |
| Driftwood | `mutedInk` | `#536564` | `#AAC5C4` | Secondary text |
| Lagoon | `lagoon` | `#006C66` | `#6EDACB` | Interactive tint |
| Sea glass | `seaGlass` | `#D8F1E9` | `#173F43` | Topic and selection backgrounds |
| Coral | `coral` | `#C5452D` | `#FF9376` | Warm emphasis |
| Sunset | `sun` | `#FFBD60` | `#FFD38C` | Decorative highlights |

Primary action capsules keep white labels on deep teal `#006861` in both appearances. [Theme.swift](Sources/Theme.swift) owns the palette. Both targets draw the [illustrated coastline](../Shared/CoastArt.swift) from the same paths.

**Typography.** Use bold New York via `Font.beach` for the editorial hierarchy. Use San Francisco text styles for controls, episode descriptions and long transcripts. Give changing timestamps monospaced digits so the layout stays steady. Check wrapping and spoken labels at larger Dynamic Type sizes using Apple's [typography](https://developer.apple.com/design/human-interface-guidelines/typography) and [accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) guidance.

**Navigation and motion.** Each [tab](https://developer.apple.com/design/human-interface-guidelines/tab-bars) owns a navigation stack. The mini player uses the tab accessory on iOS 26+ and a safe-area inset on older systems. The cover expands as playback starts and the waveform moves while playing. With Reduce Motion enabled, preserve the time readout and state changes without decorative movement. See Apple's [motion guidance](https://developer.apple.com/design/human-interface-guidelines/motion).

## Prototype boundaries

The 12 shows and cover images come from the [curated catalog](../BetterPodcasts/Resources/Catalog.json). Source summaries paraphrase the [Ask HN discussion](https://news.ycombinator.com/item?id=50876124). Episode listings, guest appearances, transcripts and answers are illustrative. Review artwork rights before distribution.

[Demo.swift](Sources/Demo.swift) keeps state in memory. Relaunch to reset it. Playback advances a simulated clock without audio. Transfers, transcription, search and answers use fixtures. The prototype never opens the production Relate database. See the [production architecture](../README.md#architecture), [player guide](../Docs/PlayerGuide.md) and [device checks](../Docs/Delivery.md#evidence-and-sign-off) for real media, persistence and local inference.
