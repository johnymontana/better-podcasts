# Related Podcasts

Design in discussion · D1–D3, L1–L3, R1–R3

## Destination

In **Related Podcasts**, iPhone and iPad listeners can resume from Home, trace connections in Discover and take their library offline in a light or dark Relate design with 2D Archie and a hint of the coast.

## Scope

The name honors the [Relate database](../../../README.md#relate) that connects recommendations, shows and listening history on the device. Redesign navigation and layouts, rename the production and design projects, and refresh the icon, masthead, reading and listening surfaces, controls and accessibility. The [nine listener stories](../../../DesignSpike/UserStories.md) provide the review routes.

The design excludes changes to the catalog, recommendation rules, model behavior, playback, networking and saved data. Existing libraries, downloads, progress and queues must survive the update. Publishing a release and renaming the GitHub repository are separate work.

## What exists

- The production [manifest](../../../project.yml) sets the Home Screen name. The [masthead](../../../Shared/CoastArt.swift) draws two words and announces a single heading. Settings, [alerts](../../../BetterPodcasts/BetterPodcastsApp.swift), [library recovery](../../../BetterPodcasts/Views/LibraryUnavailable.swift) and their UI tests also use the old name.
- The [Postcard study](../../../DesignSpike/README.md#postcard-design-system) and production share the illustrated coast on Discover and Offline and the [player backdrop and scrubber](../../../Shared/TideScrubber.swift). They have separate [production](../../../BetterPodcasts/Views/Design.swift) and [preview](../../../DesignSpike/Sources/Theme.swift) palettes and heading styles. Several buttons set their own white foreground. The mock’s [theme guide](../../../DesignSpike/Sources/CoastApp.swift) demonstrates the old swatches and type.
- [Production Discover](../../../Docs/Screenshots/Discover.png) can open offline with initials and no player. The [mock](../../../DesignSpike/Previews/home.png) has covers and simulated playback. A new identity must work in either case. Keep the real HN episode collection and its source links.
- The bundle identifier participates in [background downloads](../../../BetterPodcasts/Services/AppServices.swift). The database is `BetterPodcasts.rl`. The [notes task](../../../BetterPodcasts/Model/IndexPreparation.swift) and [transfer records](../../../BetterPodcasts/Services/AudioFiles.swift) also have durable identifiers. A global rename would risk breaking an upgrade. See [ADR-0003](../../../Docs/adr/0003-on-device-library.md) and [ADR-0011](../../../Docs/adr/0011-offline-mode.md).

## Decisions

### Rename both apps and protect installed libraries

**Related Podcasts** is the app name, including the final **d**. **Relate** remains the database name. Set the app title as accessible text. Adding a letter to the supplied database logo would misidentify both products.

| Surface | New name |
| --- | --- |
| Production app and spoken title | Related Podcasts |
| Production project, app target, module and scheme | `RelatedPodcasts` |
| Unit and UI test targets | `RelatedPodcastsTests`, `RelatedPodcastsUITests` |
| Design study label | Related Podcasts • Design |
| Design project, app target, module and scheme | `RelatedPodcastsDesign` |
| Walkthrough target | `RelatedPodcastsDesignUITests` |

A display-only rename leaves developers opening the old brand. Change both XcodeGen manifests, regenerate both projects and review the shared schemes, generated plist and pinned Relate 1.6.0 lockfile. Update test imports and selectors, alert and recovery expectations, [CI scheme handling](../../../scripts/ci/test.sh), generated-project checks, workflow paths, baseline readers and current run instructions. Include the title of the [architecture diagram](../../../Docs/Diagrams/Architecture.svg). Keep historical records intact.

Keep the installed app’s `com.johnymontana.BetterPodcasts` bundle ID, the distinct design bundle ID, `BetterPodcasts.rl`, Application Support paths, preference keys, background session, `.notes` task and transfer attribute unchanged. No copy into a new container, reset or renamed database. Preserve the catalog’s [pinned paths](../../../Data/CatalogRelease.sha256) by keeping physical source directories in place. Changing a target’s name does not require moving its sources.

### Start with listening

Use four destinations in this order on iPhone and compact iPad. Keep one navigation history per destination. Switch tabs without losing the current query, filter, scroll position or selection. Keep each destination reachable with the mini player visible.

| Destination | First content and actions |
| --- | --- |
| **Home** | Open here on launch. Lead with Continue listening when a current or unfinished episode exists. Otherwise show a locally available shelf and a path into Discover. Show Offline near the top in both states, then Up Next. |
| **Discover** | Browse the local show shelf, Episodes mentioned on HN, a pair of connected shows and new episodes with topic and availability filters. Keep See all and Settings reachable. |
| **Library** | Put Build a mix and Offline in the first section. Keep Up Next, saved episodes, history, guest credits, playlists and followed shows easy to scan. |
| **Search** | Start with the field, scope and filters. Keep opt-in answers secondary to matches. Preserve the query when opening a source and returning. |

Home brings the existing [unfinished listening history](../../../BetterPodcasts/Views/LibraryViews.swift) forward. Use a single entry for the current episode and keep it out of the pending queue. Opening Home or restoring a session never starts playback. A first installation offers a tappable show immediately, with no simulated history, downloads or empty player bar. Keep a visible Settings control on Home as well.

**Offline** opens in one tap from either Home or Library. Both links open the same readiness and trip flow with the same selection and network policy. Back returns to the originating screen. Preserve direct access from mix recovery without discarding its inputs. A fifth tab would duplicate those shortcuts. Dropping Offline into Settings would make preparation hard to find. The mode switch remains in Offline and Settings. Opening a status summary never toggles the mode or downloads anything.

### Show why two podcasts belong together

In Discover, show two labeled covers joined by a quiet line. Each cover opens its show. A separate **See who recommended both** action opens the contributor and post list, then the existing offline thread. For example, the [reviewed pair](../../../README.md#offline-discussion) Acquired and Dan Carlin’s Hardcore History has the reason **2 people recommended both shows**. Always use the current data and handle singular wording.

Reuse [positive recommendations](../../../BetterPodcasts/Model/DiscussionRepository.swift) and [supporting posts](../../../BetterPodcasts/Views/Discussion.swift). Count distinct contributors. Mentions, shared topics and possible episode matches cannot stand in for that evidence. Keep show-level discovery in place too. A standalone graph browser would add a navigation model for a question a pair and one sentence can answer.

Keep this section independent from initial shelf readiness. Hide a pair without support, recheck on revision changes, discard stale results and withdraw old links. Show initials for missing covers. The text and evidence link must make sense when the connecting line is hidden. Never add a remote lookup for the pairing.

### Adapt the same journeys to iPad

On wide iPad use a native sidebar for the four destinations plus direct shortcuts such as Offline and Up Next. Give lists and the selected detail separate columns when space permits. Keep the list visible while inspecting a show, episode or recommendation source. With less space, collapse the sidebar first, then show one route at a time. Keep the selected item, its parent, search state and playback through resizing, rotation and larger type. Do not stretch phone rows across a landscape screen.

### Keep transport in reach

Keep the persistent [mini player](../../../BetterPodcasts/Views/Player.swift) and its existing iOS 17 inset and newer system accessory behavior. Tapping the title expands Now Playing with publisher artwork, title, waveform, elapsed and remaining time and transport first. **Up Next** and **Transcript** each take one tap. Both retain their own space for editing or reading. An always-expanded queue or transcript would compete with transport on smaller screens. Keep [seek and timer behavior](../../../Docs/adr/0018-player-controls.md), speed, output and queue recovery unchanged.

### Review the study first

Refresh the [Postcard project](../../../DesignSpike/project.yml), [theme guide](../../../DesignSpike/Sources/CoastApp.swift), [preview routes](../../../DesignSpike/README.md#try-the-main-journeys), [walkthroughs](../../../DesignSpike/Walkthrough/Walkthrough.swift) and story screenshots first. Keep Postcard as the name of the study. Add direct entry to Home, Discover and the first-run case. Preserve existing preview arguments including Offline. Compare both device families before matching production. This gives both apps one current design target. Keep all simulated data and services inside the study. In the real app, respect the current library, local evidence and verified files.

### Keep a hint of the coast

Retain a slim horizon line on Home, Discover and Offline. Leave room for the title, show shelf and readiness information by retiring the full landscape. A low, gently curving line can sit behind the player cover. Keep the actual scrubber visually distinct and interactive. Avoid a second moving waveform.

Use an original app icon with **two circular nodes joined by a waveform on navy**. One node represents a recommendation and the other an episode. This keeps the sound cue from the orange icon and adds a connection. No database logo edits or mascot substitution. Test small icon legibility.

### Give both appearances equal care

**Two appearances** share the same hierarchy and meaning. Give light mode its own readable surfaces and controls. A single dark interface would lose the requested light appearance. Keep the artwork and fonts local so the design works before a connection or publisher refresh.

### Give Archie a place in everyday listening

**Archie** brings small moments of recognition to several screens. Preserve the supplied illustration and its proportions. A repeated row avatar would compete with publisher covers. Include populated Library and mix previews so regular listeners see Archie after the first launch. Use the supplied 2D face for everyday moments, reserve sparkles for a milestone and keep the player and reading surfaces clear. A listener must understand every state and action with the art hidden.

## Brand references

The supplied **Relate-Brand-Assets Final 2** kit (v1.0, November 2026) contains the original artwork in `01_Logo`, `02_Icon` and `04_Mascot`. Its README and six-color file differ from the [visual identity deck](https://docs.google.com/presentation/d/11vYBV79SGS2tjHrcDRdlOeX4_Iccx315NRQZDfQW7vA/edit?usp=sharing). The deck’s slide 21 describes the older guide’s pending color and font update.

| Reference | Implication for the design |
| --- | --- |
| Slides 4–5, 11–13 | Keep the database mark separate and unaltered. For a full mark, honor the kit’s larger 120 px minimum and the deck’s wider one-arch clear space. |
| Slides 6–7, 14–17 | Use the ten-color palette for UI. Keep the kit’s original colors inside its supplied art, including its slightly different green. Navy, generous space and one focal point carry the visual hierarchy. |
| Slide 8 | Public Sans Bold for headlines and Regular for reading. The deck uses Fira Code for short mono labels where the kit names IBM Plex Mono for code. Neither font family ships in the project or the supplied folder. |
| Slides 9–10, 12, 19 | The regular face, plain arch and sparkling Flair have different roles. The deck reserves 3D poses for special uses outside product UI. Keep Archie off cyan and place Flair on a dark field. |

## Open questions

- What balance of dark and light surfaces, brand type and accent colors should the two appearances use?
- Where do Archie and the database credit belong? What movement helps?
- Which details should change after reviewing the visual examples?
