# Related Podcasts

Design in discussion · D1–D3, L1–L3, R1–R3

## Destination

Listeners can follow all nine journeys in **Related Podcasts** through redesigned iPhone and iPad navigation, Relate light and dark themes, a trace of coastline and playful 2D Archie cameos, keeping their existing library.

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

### Keep a hint of the coast

Retain a slim horizon line on Discover and Offline. Leave room for the title, show shelf and readiness information by retiring the full landscape. A low, gently curving line can sit behind the player cover. Keep the actual scrubber visually distinct and interactive. Avoid a second moving waveform.

Use an original app icon with **two circular nodes joined by a waveform on navy**. One node represents a recommendation and the other an episode. This keeps the sound cue from the orange icon and adds a connection. No database logo edits or mascot substitution. Test small icon legibility.

### Give Archie a place in everyday listening

**Two appearances** share the same hierarchy and meaning. Give light mode its own readable surfaces and controls. A single dark interface would lose the requested light appearance. Keep the artwork and fonts local so the design works before a connection or publisher refresh.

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

- What should open first and which destinations deserve a persistent place on the phone?
- How should navigation and detail views use the iPad’s extra room?
- What should lead each screen, including Now Playing? How should the design study track those changes?
- Which visual and motion details should guide implementation?
