# Better Podcasts

Native SwiftUI podcast player for iPhone and iPad. Target iOS 17+ with Swift 6.
Start with [README.md](README.md) for current behavior. [Offline discovery](Docs/OfflineDiscovery.md)
is a plan. Treat its experiments and proposed features as separate from the shipping app.

Use the [agent guide](Docs/Delivery.md) to pick an unblocked issue, check what
other issues own and identify the release checks for any outstanding device work.
Keep the issue's Dependencies list and GitHub blockers consistent when reshaping work.

## Design target and listener stories

Use the [Postcard mockup](DesignSpike/README.md) as the target for navigation,
visual hierarchy, typography, color and motion. Open
[BetterPodcastsDesign.xcodeproj](DesignSpike/BetterPodcastsDesign.xcodeproj)
and run the `BetterPodcastsDesign` scheme. Start on Discover or pass a launch
argument such as `-preview mix`. The [design guide](DesignSpike/README.md#postcard-design-system)
and [screenshots](DesignSpike/Previews/) cover the visual details.

Before implementing an issue, read its **Design reference** and the matching
[listener stories](DesignSpike/UserStories.md). The issue's work ID (e.g. 4E)
and the listener's story ID (e.g. L3) serve different purposes. Keep both.

| Story | Journey to review | Starting point |
|---|---|---|
| [D1](DesignSpike/UserStories.md#d1-browse-the-local-catalog) | Browse cached shows, follow and distinguish local audio | Discover → show |
| [D2](DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) | Trace recommendations to posts and replies | `-preview show` or `-preview thread` |
| [D3](DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) | Search across sources and filter playable results | `-preview search` |
| [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume) | Save, reorder, queue and resume | `-preview library` or `-preview player` |
| [L2](DesignSpike/UserStories.md#l2-prepare-and-play-offline) | Check readiness, prepare a trip and handle missing files | `-preview offline` |
| [L3](DesignSpike/UserStories.md#l3-build-a-time-limited-mix) | Preview a time-limited mix before changing the queue | `-preview mix` |
| [R1](DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts) | Read a transcript and seek to a verified passage | `-preview transcript` |
| [R2](DesignSpike/UserStories.md#r2-verify-shared-guest-credits) | Inspect guest credits across shows | Library → Guests |
| [R3](DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions) | Check answer sources and the fallback with answers off | Discover → Settings, then Search |

- On new or revised issues, link to the Postcard guide, Xcode project, relevant
  screenshots and individual story headings on GitHub. Include the screen route
  and a concrete design check. Keep the story guide's backlinks in sync. For
  infrastructure and QA, name the listener journey being protected.
- For UI changes, compare the production flow with the mock on iPhone and iPad.
  Check larger text, dark appearance, VoiceOver labels and Reduce Motion. Cite
  the story IDs, evidence and intentional differences in the change description.
- Keep sample content and simulated services in `DesignSpike/`. The
  [mock walkthroughs](DesignSpike/Walkthrough/Walkthrough.swift) exercise interaction
  design. Verify real persistence, offline guarantees, playback, inference and
  performance against production acceptance criteria and accepted ADRs.

## Before changing a contract

Query the [decision vault](Docs/adr-vault.md) from the repository root, then read the
relevant records. The Relate 1.6.0 CLI can open the checked-in Markdown directly.

```sh
relate --load Docs --mode table \
  'MATCH (a:adr) RETURN a.name, a.area, a.status, a.title ORDER BY a.name DESC LIMIT 20'
```

- Write one ADR **before implementation** for changes to catalog eligibility, identity,
  storage or migrations, playback and offline guarantees, data leaving the device,
  model or dependency choices, or other hard-to-reverse contracts. Fixes within an
  existing decision, styling and routine refactors can go straight to tests and code.
- A proposal can land alone. Its implementation merges with the governing decision
  accepted in the same change or earlier. Record agreement in review. Cite the ADR
  in the change description. Replace accepted decisions with a linked successor
  and preserve their reasoning.
- Hand-edit `Docs/adr/`. Use `--load Docs` or `-d Docs --read-only` for queries.
  Never open the tracked vault writable. If the CLI is unavailable, read the
  Markdown directly and report that validation remains outstanding.
- Keep the vault, its schema and experiments outside the app targets. Run
  `python3 scripts/check_adrs.py` after changing decisions or the ontology.

## Engineering practices

- **Catalog.** Every show must trace to the [original Ask HN post or a reply](https://news.ycombinator.com/item?id=50876124).
  Verify the source and public audio feed. Preserve stable IDs, unique feeds and
  HTTPS URLs in [Catalog.json](BetterPodcasts/Resources/Catalog.json). A mention
  alone does not establish a recommendation.
- **Boundaries.** Keep rendering in `Views/`, UI state and coordination in
  `@MainActor AppModel`, media and feed work in `Services/`, and Cypher in the
  persistence layer starting at [LibraryStore](BetterPodcasts/Model/LibraryStore.swift).
  Respect actor isolation, cancel stale work and keep blocking I/O, parsing and
  inference off the main actor. Give new OS features an iOS 17 fallback.
- **Persistence.** Bind values through Relate's typed interpolation. Commit related
  edits in one `db.write`. Keep network and media work outside transactions.
  Preserve the show-scoped GUID or audio URL identity, `PUBLISHED` links, ordered
  `CONTAINS.ordinal`, reserved queue, progress, follows and saved state. Test upgrades
  against an existing store, reopen it and repeat the migration. Surface errors
  without silently resetting the library.
- **Offline use.** Prefer available local data. Verify files before claiming
  availability. Handle interrupted downloads, missing files and failed starts
  without losing queue entries or positions. Keep playback and library controls
  usable without AI. Distinguish tested offline behavior from future guarantees.
- **Privacy and usability.** Treat feed text, comments and model output as untrusted
  data. Keep listening history and transcript contents out of logs. Use native
  controls, accessible labels, Dynamic Type and layouts that work on both device
  families. Make errors actionable and preserve the last usable state.

## Build and verify

Use Xcode 26+ and the shared `BetterPodcasts` scheme. For file membership, target
settings, Info.plist or package changes, edit [project.yml](project.yml) and run
`xcodegen generate`. Review generated project, scheme, plist and SwiftPM lockfile
changes. Keep Relate pinned unless deliberately upgrading it.

```sh
xcodebuild -project BetterPodcasts.xcodeproj -scheme BetterPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO test
```

- Substitute an installed simulator. Add a focused regression test for fixes.
  Prefer local XML, temporary Relate stores and isolated UI libraries
  (`BP_TEST_LIBRARY` UUID). Publisher-dependent tests opt in via
  `TEST_RUNNER_BP_LIVE_TESTS=1`. Keep the default suite on [local fixtures](Docs/CI.md#isolated-player-tests).
- For relevant changes, check relaunch and disconnected operation. Verify background
  transfers, interruptions and lock-screen playback on hardware when available.
  For documentation-only changes, check links, examples and the vault.
- Keep changes scoped. Update user-facing documentation with behavior changes.
  Summarize what changed, tests run and any unverified device or network cases.
  Exclude personal data, signing settings, build products and generated vault state.
