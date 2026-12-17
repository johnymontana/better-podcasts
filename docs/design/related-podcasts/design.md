# Related Podcasts

Design approved December 16, 2026 · D1–D3, L1–L3, R1–R3

## Destination

In **Related Podcasts**, iPhone and iPad listeners can resume from Home, trace connections in Discover and take their library offline in a light or dark Relate design with 2D Archie and a hint of the coast.

[![Identity sheet with the waveform icon, first launch, linked shows, populated Library and mix preview](Identity.png)](Identity.png)

*Static screen excerpts. Home uses placeholder initials. Discover uses the existing [study covers](../../../DesignSpike/Covers/) and the reviewed pair. Counts and mix contents are illustrative. The mix totals 34 + 21 + 28 = 83 minutes at 1×. These crops omit navigation, additional rows and secondary actions. They are design references, separate from simulator evidence.*

## Scope

The name honors the [Relate database](../../../README.md#relate) that connects recommendations, shows and listening history on the device. Redesign navigation and layouts, rename the production and design projects, and refresh the icon, masthead, reading and listening surfaces, controls and accessibility. The [nine listener stories](../../../DesignSpike/UserStories.md) provide the review routes.

The design preserves the catalog, recommendation rules, model behavior, playback guarantees, network policy and listener data. Existing libraries, downloads, progress and queues must survive the update. Publishing a release and renaming the GitHub repository are separate work.

## What exists

- Before the redesign, the production [manifest](../../../project.yml), Settings, [alerts](../../../BetterPodcasts/BetterPodcastsApp.swift), [library recovery](../../../BetterPodcasts/Views/LibraryUnavailable.swift) and their UI tests used the name Better Podcasts. Like the original masthead, the new [Home masthead (`HomeHeader`)](../../../Shared/Identity/PostcardArt.swift) displays the two words on separate lines and announces a single heading.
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

A display-only rename leaves developers opening the old brand. Change both XcodeGen manifests, regenerate both projects and review the shared schemes, generated plist and pinned Relate 1.6.0 lockfile. Update app entry type names, test imports and selectors, alert and recovery expectations, [CI scheme handling](../../../scripts/ci/test.sh), generated-project checks, workflow paths, baseline readers and current run instructions. Rename the About panels, launch labels, support copy, accessibility announcements and current user-facing guides. Refresh the graphic treatment of the [graph diagram](../../../Docs/Diagrams/RelateGraph.svg) while retaining its stored relationships. Update the title and visual key of the [architecture diagram](../../../Docs/Diagrams/Architecture.svg). Keep historical records intact.

Keep the installed app’s `com.johnymontana.BetterPodcasts` bundle ID, the distinct design bundle ID, `BetterPodcasts.rl`, Application Support paths, preference keys, background session, `.notes` task and transfer attribute unchanged. The rename must reopen the original store in place. Preserve the catalog’s [pinned paths](../../../Data/CatalogRelease.sha256) by keeping physical source directories in place. Changing a target’s name does not require moving its sources.

In **Settings → About**, keep the app name and version first. Add the credit “Powered by Relate” and the line “Relate connects shows, episodes and recommendations on this device.” Set the sentence as text. If a database logo accompanies it, use the supplied navy or white artwork on the appropriate field with room to spare. Keep the credit local. No external request, extra launch screen or implied publisher endorsement.

### Start with listening

Use four destinations in this order on iPhone and compact iPad. Keep one navigation history per destination. Switch tabs without losing the current query, filter, scroll position or selection. Keep each destination reachable with the mini player visible.

| Destination | First content and actions |
| --- | --- |
| **Home** | Open here on launch. Lead with Continue listening when a current or unfinished episode exists. Otherwise show a locally available shelf and a path into Discover. Show Offline near the top in both states, then Up Next. |
| **Discover** | Browse the local show shelf, Episodes mentioned on HN, a pair of connected shows and new episodes with topic and availability filters. Keep See all and Settings reachable. |
| **Library** | Put Build a mix and Offline in the first section. Keep Up Next, saved episodes, history, guest credits, playlists and followed shows easy to scan. |
| **Search** | Start with the field, scope and filters. Keep opt-in answers secondary to matches. Preserve the query when opening a source and returning. |

Home brings the existing [unfinished listening history](../../../BetterPodcasts/Views/LibraryViews.swift) forward. List the current item once in Continue listening, followed by the most recent unfinished episodes, up to three in total. The Up Next preview shows pending items. All controls refer to the same player and queue. Opening Home or restoring a session never starts playback. Offer a deliberate **Resume** action only when playable. For missing audio, open the existing recovery options and preserve the saved position. A first installation offers a tappable show immediately, with no simulated history, downloads or empty player bar. Home’s **See all** opens the full catalog in Discover. Keep a visible Settings control on Home as well.

**Offline** opens in one tap from either Home or Library. Both links open the same readiness and trip flow with one selection per session and one network policy. Show the library’s verified count or **No audio downloaded** on the shortcut. Inside Offline, separate that library total, the network mode and the selected trip’s own readiness. Back returns to the originating screen. Preserve direct access from mix recovery without discarding its inputs. Promoting Home keeps listening one tap away, while a fifth tab would duplicate the Offline shortcuts. Dropping Offline into Settings would make preparation hard to find. The mode switch remains in Offline and Settings. Opening a status summary never toggles the mode or downloads anything.

### Show why two podcasts belong together

In Discover, show two labeled covers joined by a quiet line under **Recommended together**. Use the first featured show as the seed and its first supported result in the existing order. This gives a repeatable starting point without a new ranking or dependence on listening history. Each cover opens its show. A separate **See who recommended both** action opens the contributor and post list, then the existing offline thread. For example, the [reviewed pair](../../../README.md#offline-discussion) Acquired and Dan Carlin’s Hardcore History has the reason **2 people recommended both shows**. Always use the current data and handle singular wording.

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

Use an original app icon with **two circular nodes joined by a waveform on navy**. One node represents a recommendation and the other an episode. This keeps the sound cue from the orange icon and adds a connection. Check that it still reads as audio at small sizes.

### Let listeners choose the appearance

Add a native **Appearance** picker in Settings with **System**, **Light** and **Dark** in both apps. Default to **System**, following live system changes. Either explicit choice overrides the system until changed. Apply it immediately to the entire scene, including the currently presented sheet, player, forms, search and subsequent presentations. A theme change preserves each navigation stack, scroll position, query, playback and open edit.

Remember the choice locally across launches, separately for the two apps. Use a small app preference, independent of the library database, so launch, recovery and an offline reopen can use it too. An absent or unknown value follows System. Keep the study’s simulated listening state disposable. A system-only theme would prevent a listener from keeping a dark player in daylight.

### Give Archie a place in everyday listening

Let Archie accompany everyday tasks in the populated Library and mix previews. Restricting the character to empty states would hide it from returning listeners. A repeated row avatar would compete with publisher covers. Every status and action must make sense with art hidden.

## Visual direction

### Color by purpose

Use the deck’s ten colors for authored UI. Leave publisher artwork, original mascot pixels and native system semantics intact. Aim for broad fields of navy with small areas of cyan and green. The deck’s dark-heavy proportions inform the masthead and dark appearance. The Home masthead stays navy in both appearances. The dark Discover example uses a navy section over a near-black page. Light mode keeps the long reading surfaces light.

| Element | Light | Dark |
| --- | --- | --- |
| Page and reading surface | Light Gray `#FCF9F6` | Black `#181414` |
| Highlighted group | Cream `#F2EAD4` | Darkest Baltic `#002B43` |
| Titles and body | Darkest Baltic `#002B43` | Light Gray `#FCF9F6` |
| Secondary copy | Dark Gray `#4F4E4D` | Cream `#F2EAD4` |
| Links, active icons and played waveform | Mid Baltic `#0A6190` | Light Baltic `#8FE3E8` |
| Primary action | Light Gray on Darkest Baltic | Darkest Baltic on Light Baltic |
| Verified download with check and text | Forest `#145439` | Light Forest `#90CB62` |
| Optional single focal accent | Highlight Yellow `#FAFF00` with navy ink | Highlight Yellow with navy ink |

Use actual surface contrast, including on an inverted section. Darkest Baltic on Light Baltic gives **10.04∶1**, Light Gray on Darkest Baltic **14.03∶1**, and Mid Baltic on Cream **5.60∶1**. Light Gray on Light Baltic gives only **1.40∶1**. Replace each hard-coded white foreground together with its button fill. Check final text at 4.5∶1 or better and essential icons and boundaries at 3∶1 or better. These design checks use solid sRGB colors. Recheck system materials, disabled controls and highlights on the device.

Prefer zero yellow accents to competing highlights. Reserve yellow for at most one focal detail, such as the active transcript match with navy text. Use a separate shape or underline for other matches. Keep possible matches and missing audio explicit with a label and symbol. A color shift alone must never imply a verified recommendation or download.

### Typography and layout

Follow the deck where the sources differ. Use **Public Sans Bold** for the app name, page titles and section headings. Use **Public Sans Regular** for listener copy, dates, descriptions and transcripts. Set action labels and episode titles with clear emphasis. Base the compact layout on a 34 pt page title, 22 pt section heading, 17 pt body and 13–15 pt supporting copy, scaled relative to native text styles. Let the two-line Home title grow. VoiceOver announces it once.

Use **Fira Code Regular** for elapsed and remaining times, cue timestamps and short technical labels such as post IDs. Keep changing digits aligned. Use full, natural spoken values for assistive technology. A fixed-width face across body copy would crowd narrow screens. The sketches show hierarchy and spacing. Verify the final font metrics in Postcard.

Keep native navigation, alerts, pickers, menus and symbol rendering. Bundle the selected faces and notices locally. Fall back to matching system styles for missing faces or glyphs. Use the same semantic colors, type roles and brand assets in both apps. Avoid two drifting palettes and ad hoc surface overrides. Keep the existing 20 pt compact gutter and center reading columns on iPad. Let the title wrap and the layout reflow as space changes.

### Archie by context

| Location | Treatment |
| --- | --- |
| Home | The original 2D face at roughly 76 pt wide by the title above the horizon. Keep the Settings target clear. |
| Library | A 52–60 pt face beside **Build a mix**, also when the library is populated. The whole row has one action. |
| Mix preview | A 40–48 pt companion beside **Your mix**. Leave the time budget, exclusion controls and confirmation unobscured. |
| Search | A small face beside a completed **No matches** state. Keep the reason and filter recovery first. No character during loading, errors or results. |
| Offline | Place Flair on navy beside **Available offline** only for a confirmed, nonempty, fully verified selection. Respect [trip pin rules](../../../Docs/adr/0014-trip-pins.md). Hide it as soon as the scope changes or a file is missing. |
| Player, reader, source evidence and recovery | Leave the space to publisher artwork, text, transport, recovery and source actions. |

Use `04_Mascot/SVG/archie-mascot.svg` and `archie-mascot-flair.svg` at their original proportions. Preserve the complete sparkles. Use the supplied matching PDF or PNG if needed for rendering. Do not redraw, crop, recolor, attach props or mix 3D and 2D. Allow one Archie per visible composition, including split views. A foreground sheet or detail takes priority. Hide decorative art from VoiceOver and hit testing.

**Motion.** Keep Archie still throughout the app. The sole transition is a soft, roughly 200 ms fade of the whole Flair image when the visible, selected trip changes from incomplete to fully ready. Show the check, count and status immediately. Never delay actions. No loop, bounce, sound or haptic. An already-ready trip opens with the image in place. Scrolling, returning, changing appearance, switching to a ready trip or reopening the app never replays it. With Reduce Motion, show the same final frame immediately. Keep the existing reduced-motion behavior of cover and waveform.

**Icon and coastline.** Center a short, light five-bar waveform between cyan and green circular endpoints on a solid navy square. Use the system mask. Keep text, the database mark and Archie out of the icon. The horizon is a shallow still line with one small ripple, clear of text, system controls and the scrubber. Decorative nodes and swells have no touch or accessibility targets.

## Brand references

The supplied **Relate-Brand-Assets Final 2** kit (v1.0, November 2026) contains the original artwork in `01_Logo`, `02_Icon` and `04_Mascot`. Its README and six-color file differ from the [visual identity deck](https://docs.google.com/presentation/d/11vYBV79SGS2tjHrcDRdlOeX4_Iccx315NRQZDfQW7vA/edit?usp=sharing). The deck’s slide 21 describes the older guide’s pending color and font update.

| Reference | Implication for the design |
| --- | --- |
| Slides 4–5, 11–13 | Keep the database mark separate and unaltered. For a full mark, honor the kit’s larger 120 px minimum and the deck’s wider one-arch clear space. |
| Slides 6–7, 14–17 | Use the ten-color palette for UI. Keep the kit’s original colors inside its supplied art, including its slightly different green. Navy, generous space and one focal point carry the visual hierarchy. |
| Slide 8 | Public Sans Bold for headlines and Regular for reading. The deck uses Fira Code for short mono labels where the kit names IBM Plex Mono for code. Neither font family ships in the project or the supplied folder. |
| Slides 9–10, 12, 19 | The regular face, plain arch and sparkling Flair have different roles. The deck reserves 3D poses for special uses outside product UI. Keep Archie off cyan and place Flair on a dark field. |

## How to verify the design

Use [Postcard walkthroughs](../../../DesignSpike/Walkthrough/Walkthrough.swift) to review the interactions first. Then repeat against the production scheme on iPhone and iPad. Keep the screen names, spoken labels and actions consistent across both. Only production can demonstrate an upgrade, offline safety, verified audio or actual playback.

| Listener journey | Review route and pass condition |
| --- | --- |
| [D1](../../../DesignSpike/UserStories.md#d1-browse-the-local-catalog) | Start offline with a fresh library. Home shows an immediately usable local show, a readable fallback initial and no sample player. Open that show, follow it and see it in Library. Discover still offers all shows and the HN collection. |
| [D2](../../../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) | Discover → Recommended together → See who recommended both → post → reply. Verify the reason and distinct count with the reviewed pair. Remove support in a test revision and confirm no stale link remains. Keep possible matches clearly separate. |
| [D3](../../../DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) | Search a cached phrase, filter by On this device, open a result and return through a tab switch or iPad resize. Keep the query, scroll position and filter. At default iPhone portrait size keep room for two complete keyword matches. A miss retains recovery actions. |
| [L1](../../../DesignSpike/UserStories.md#l1-save-queue-and-resume) | Return through Home with a paused episode and a pending queue. Expand and collapse the player, open Up Next, reorder, save and relaunch. Preserve time and order. A failed start must leave the queue intact. |
| [L2](../../../DesignSpike/UserStories.md#l2-prepare-and-play-offline) | Enter Offline from Home and Library. Compare zero downloads, three verified files and a trip with one missing file. The library total, selected trip and network switch stay distinct. A missing file removes any ready celebration. Verify offline relaunch and retry. |
| [L3](../../../DesignSpike/UserStories.md#l3-build-a-time-limited-mix) | Library → Build a mix → 90 minutes. Check time at two speeds. Exclude and undo, cancel, save separately, then explicitly confirm replacement. With no downloads, visit Offline and return with choices intact. Keep [mix guarantees](../../../Docs/adr/0021-time-limited-mixes.md). |
| [R1](../../../DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts) | Now Playing → Transcript. Search and read large text without audio. Show a jump only for a [verified passage](../../../Docs/adr/0027-transcript-passages.md) tied to this recording. |
| [R2](../../../DesignSpike/UserStories.md#r2-verify-shared-guest-credits) | Library → Guests → appearances. Compare the credited shows and open the [publisher evidence](../../../Docs/adr/0017-guest-credits.md). A mention alone earns no credit. |
| [R3](../../../DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions) | Home or Discover → Settings → answers off → Search. Preserve keyword results, the local thread and the explanation for withheld excerpts. Check the optional path still requires [current sources](../../../Docs/adr/0029-answer-citations.md) and explicit action. |

**Appearance and motion.** Switch System → Light → Dark with a query, an open player and a prepared playlist. Check both explicit settings survive a relaunch and ignore system changes. Return to System and change the device appearance. Verify the navy masthead and contrast on sheets and controls. Complete a trip, scroll away and back, change appearance, then remove one file. Check the one-time transition, its absence under Reduce Motion, and immediate withdrawal of the success state.

**Accessibility and evidence.** Compare both appearances at default and maximum Dynamic Type, in compact width, iPad split view and landscape. Give actions at least 44 × 44 pt. Wrap names and counts, stack paired shows when needed and hide decoration before sacrificing text. Keep scroll content clear of system indicators, the sidebar and the mini player. Verify VoiceOver order, adjustable seeking, contrast, Differentiate Without Color and Reduce Motion. Refresh the current [guide](../../../Docs/PlayerGuide.md), [story references](../../../DesignSpike/UserStories.md), mock previews and [production screenshots](../../../Docs/Screenshots/) with identified sample data and intentional differences.

**Upgrade and CI.** Install over an existing build with a temporary library containing follows, a saved episode, queue, progress, verified media and a trip. Reopen offline twice, preserving the same files and policy. Include background transfer continuity on hardware. Check the generated projects from clean sources, resolve only the pinned package, and confirm the renamed [CI lanes](../../../Docs/CI.md#run-locally) execute the expected suites and produce their result files. Compare time to a tappable show with the existing [launch baseline](../../../BetterPodcastsUITests/LaunchBaselineUITests.swift). Do not substitute a faster decorative event. Keep startup recovery and privacy-safe support codes intact. Record real hardware results separately under [release checks](../../../Docs/Delivery.md#evidence-and-sign-off).

## Research for implementation

- Confirm font redistribution terms, exact bundled faces, registration names, text metrics and Dynamic Type fallback on iOS 17 and newer. Verify the icon in the smallest system presentation, the Home Screen label at narrow widths and the two installs side by side.
- Check compact and expanded navigation transitions with a player sheet or mix open. Prove that a resize or a shortcut never creates a second player, loses a pending confirmation or pops an unrelated tab.
- Inventory external CI status checks during the rename. Coordinate any required check-name migration or retain the required display label until the rule changes. Keep historical baselines identifiable. Measure the new offline first launch independently of the optional pair query.
