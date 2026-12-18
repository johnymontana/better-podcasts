# Related Podcasts

Related Podcasts is a native SwiftUI player for iPhone and iPad, built with Swift 6
for iOS 17+. Start with the [app overview](README.md), [player guide](Docs/PlayerGuide.md),
[architecture](README.md#architecture) and [Relate graph](README.md#relate).
Use the [documentation index](Docs/README.md) for test procedures and data sources
and the [contributing guide](CONTRIBUTING.md) for reports and pull requests.

| Working on | Start here |
| --- | --- |
| Production behavior | [RelatedPodcasts](RelatedPodcasts.xcodeproj) · `BetterPodcasts/`, `BetterPodcastsTests/` and `BetterPodcastsUITests/` |
| Design and interaction | [RelatedPodcastsDesign](DesignSpike/RelatedPodcastsDesign.xcodeproj) · `DesignSpike/` and the [shared identity](Shared/Identity/) |
| Catalog or episode evidence | [Reviewed data](Data/Discussion/2026-12-15/Review.md) · [starter pipeline](StarterCatalog/README.md) |
| Recovery or upgrades | [Open retry work](Docs/Delivery.md#download-recovery) · [schema publication](Docs/adr/0037-schema-publication.md) · [transfer recovery](Docs/adr/0038-transfer-recovery.md) |

Check [current work](Docs/Delivery.md) and blockers before picking an issue.
Keep the issue’s Dependencies list and GitHub blockers consistent when reshaping work.
The [original plan](Docs/OfflineDiscovery.md) and its simulator probe are historical.
Keep the [independent research graph](HNPodcastGraph/README.md) and its raw data
outside the app and release catalog.

## Design target and listener stories

Use the [Postcard mockup](DesignSpike/README.md) as the target for navigation,
visual hierarchy, typography, color and motion. Open
[RelatedPodcastsDesign.xcodeproj](DesignSpike/RelatedPodcastsDesign.xcodeproj)
and run the `RelatedPodcastsDesign` scheme. Start on Home or pass a launch
argument such as `-preview first-run`, `-preview discover` or `-preview mix`. The [design guide](DesignSpike/README.md#postcard-design-system)
and [screenshots](DesignSpike/Previews/) cover the visual details. Compare the
[production routes](Docs/Journeys.md) on compact tabs and the wide iPad sidebar.

Before implementing an issue, read its **Design reference** and the matching
[listener stories](DesignSpike/UserStories.md). The issue's work ID (e.g. 4E)
and the listener's story ID (e.g. L3) serve different purposes. Keep both.

| Story | Journey to review | Starting point |
|---|---|---|
| [D1](DesignSpike/UserStories.md#d1-browse-the-local-catalog) | Browse cached shows, follow and distinguish local audio | `-preview first-run` → show |
| [D2](DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) | Trace recommendations to posts and replies | `-preview discover` → Recommended together |
| [D3](DesignSpike/UserStories.md#d3-search-by-phrase-or-idea) | Search across sources and filter playable results | `-preview search` |
| [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume) | Save, reorder, queue and resume | Home → mini player or `-preview library` |
| [L2](DesignSpike/UserStories.md#l2-prepare-and-play-offline) | Check readiness, prepare a trip and handle missing files | Home or Library → Offline |
| [L3](DesignSpike/UserStories.md#l3-build-a-time-limited-mix) | Preview a time-limited mix before changing the queue | `-preview mix` |
| [R1](DesignSpike/UserStories.md#r1-read-and-seek-in-transcripts) | Read a transcript and seek to a verified passage | `-preview transcript` |
| [R2](DesignSpike/UserStories.md#r2-verify-shared-guest-credits) | Inspect guest credits across shows | Library → Guests |
| [R3](DesignSpike/UserStories.md#r3-check-local-answers-and-control-actions) | Check answer sources and the fallback with answers off | Home or Discover → Settings, then Search |

- On new or revised issues, link to the Postcard guide, Xcode project, relevant
  screenshots and individual story headings on GitHub. Include the screen route
  and a concrete design check. Keep the story guide's backlinks in sync. For
  infrastructure and QA, name the listener journey being protected.
- For UI changes, compare the production flow with Postcard on iPhone and iPad.
  Check larger text, dark appearance, VoiceOver labels and Reduce Motion. Cite
  the story IDs, evidence and intentional differences in the change description.
- Keep the mock's sample content and simulated services in `DesignSpike/`. The
  [walkthroughs](DesignSpike/Walkthrough/Walkthrough.swift) exercise interaction
  design. Use the production scheme for persistence, media, search, inference,
  performance and offline tests.
  A fresh install has no audio or sample playback. The [reviewed catalog](Data/Discussion/2026-12-15/Review.md)
  uses reviewed and generated episode labels and withholds HN comment text. Guest matches need
  explicit credits. Timed jumps need evidence tied to the exact local recording.

Keep the [architecture](Docs/Diagrams/Architecture.svg) and [graph](Docs/Diagrams/RelateGraph.svg)
in sync with changes to the app. Use circles for graph nodes and label arrows
with the stored relationship types. Refresh [production screenshots](Docs/Screenshots/)
when a documented route changes. Keep the [README tour](Docs/Showcase/README.md)
and [test evidence](Docs/Journeys.md) distinct. Identify the device, scheme,
appearance, fixtures and any staged listening state. Use a disposable library.

## Before changing a contract

Query the [decision vault](Docs/adr-vault.md) from the repository root, then read the
relevant records. The Relate 1.6.0 CLI can open the checked-in Markdown directly.

```sh
relate --load Docs --mode table \
  'MATCH (a:adr) RETURN a.name, a.area, a.status, a.title ORDER BY a.name DESC LIMIT 50'
```

- Write one ADR **before implementation** for changes to catalog eligibility, identity,
  storage or migrations, playback and offline guarantees, data leaving the device,
  model or dependency choices, or other hard-to-reverse contracts. Fixes within an
  existing decision, styling and routine refactors can go straight to tests and code.
- A proposal can land alone. Its implementation merges with the governing decision
  accepted in the same change or earlier. Record agreement in review. Cite the ADR
  in the change description. Replace accepted decisions with a linked successor
  and preserve their reasoning. Follow [replacement links](Docs/adr-vault.md#replacements)
  to the current contract. Track [hardware evidence and release decisions](Docs/Delivery.md#evidence-and-sign-off)
  separately from technical agreement.
- Hand-edit `Docs/adr/`. Use `--load Docs` or `-d Docs --read-only` for queries.
  Never open the tracked vault writable. If the CLI is unavailable, read the
  Markdown directly and report that validation remains outstanding.
- Keep the vault, its schema and experiments outside the app targets. Run
  `python3 scripts/check_adrs.py` after changing decisions or the ontology.

## Engineering practices

- **Catalog.** Every show must trace to the [original Ask HN post or a reply](https://news.ycombinator.com/item?id=50876124).
  Verify the source and public audio feed. Preserve stable IDs, unique feeds and
  HTTPS URLs in [Catalog.json](BetterPodcasts/Resources/Catalog.json). A mention
  alone does not establish a recommendation. Keep raw captures out of the app.
  Review new inputs before updating the [Release checksums](Data/CatalogRelease.sha256).
- **Boundaries.** Keep rendering in `Views/`, UI state and coordination in
  `@MainActor AppModel`, media and feed work in `Services/`, and Cypher in the
  persistence layer starting at [LibraryStore](BetterPodcasts/Model/LibraryStore.swift).
  Respect actor isolation, cancel stale work and keep blocking I/O, parsing and
  inference off the main actor. Give new OS features an iOS 17 fallback.
- **Persistence.** Share the library's Relate `Database` across repositories.
  Bind values through typed interpolation. Read each page with its revision in one
  snapshot. Commit related edits in one `db.write`. Stage large imports in resumable
  batches and publish complete revisions. Keep file, network and model work outside
  transactions. Feed refresh owns metadata and must preserve listener edits.
  Preserve the show-scoped GUID or audio URL identity, `PUBLISHED` links, ordered
  `CONTAINS.ordinal`, reserved queue, progress, follows and saved state. Test upgrades
  against an existing store, reopen it and repeat the migration. Surface errors
  without silently resetting the library.
- **Offline use.** Prefer local data. Check [NetworkPolicy](BetterPodcasts/Services/NetworkPolicy.swift)
  at dispatch, including background resumes, streams and external links. Offline
  mode blocks new requests immediately while earlier work drains. **On this device**
  filters by verified audio without changing that policy. Recheck files at use,
  respect all pins and [confirm playback](Docs/adr/0013-confirmed-playback.md)
  before advancing Up Next or adding to History. Preserve position and order on failure.
- **Trip preparation.** Home and Library share the Offline selection. Explicit
  sheets own their [drafts](BetterPodcasts/Model/Trip.swift). Recheck the chosen
  window, publication and recording before using a preview. Keep an unsuccessful
  save retryable without changing a different selection.
- **Optional features.** Keep keyword and graph search, mixes and playback usable
  without a model. [Embeddings](Docs/RankingEvaluation.md) and [single-download speech](Docs/TranscriptEvaluation.md)
  are Debug evaluations. Bulk speech stays disabled. [On-device answers](Docs/AnswerEvaluation.md)
  start off. Require explicit requests
  and validate excerpts against current local sources. Models cannot take actions.
- **Privacy and usability.** Treat feed text, comments and model output as untrusted
  data. Keep listening history, transcripts, prompts and responses out of logs. Use native
  controls, accessible labels, Dynamic Type and layouts that work on both device
  families. Make errors actionable and preserve the last usable state.

## Build and verify

Open [RelatedPodcasts.xcodeproj](RelatedPodcasts.xcodeproj) in Xcode 26+ and
use the shared `RelatedPodcasts` scheme. The test targets are `RelatedPodcastsTests`
and `RelatedPodcastsUITests`. Keep the existing `BetterPodcasts*/` source directories,
bundle identifiers and `BetterPodcasts.rl` path. For file membership, target
settings, Info.plist or package changes, edit [project.yml](project.yml) and run
`xcodegen generate`. For the [design project](DesignSpike/project.yml), run
`(cd DesignSpike && xcodegen generate)`. Review generated project, scheme,
plist and SwiftPM lockfile changes. Keep Relate pinned to 1.6.0 unless
deliberately upgrading it. See
[CI](Docs/CI.md#run-locally) for Xcode 26.6, iOS 26.5 and XcodeGen 2.46.0.

```sh
xcodebuild -project RelatedPodcasts.xcodeproj -scheme RelatedPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17' \
  -parallel-testing-enabled NO -onlyUsePackageVersionsFromResolvedFile test
```

- Substitute an installed simulator. Add a focused regression test for fixes.
  After SwiftPM resolves, the default suite uses [local fixtures](Docs/CI.md#isolated-player-tests)
  for feeds, artwork, transcripts and muted audio. Use temporary Relate stores.
  Give each UI test a fresh
  `BP_TEST_LIBRARY` UUID and reuse it only for relaunch. Only the two
  [live publisher tests](Docs/CI.md#live-publishers) should skip. They require
  `TEST_RUNNER_BP_LIVE_TESTS=1`.
- To run the isolated CI checks on the pinned simulator, use
  `bash scripts/ci/test.sh RelatedPodcasts "$(mktemp -d)"`. For Postcard use
  `bash scripts/ci/test.sh RelatedPodcastsDesign "$(mktemp -d)"`. Keep the
  [protected GitHub check names](Docs/CI.md) stable. For a new request path
  extend [isolation tests](BetterPodcastsTests/FixtureIsolationTests.swift) and
  repeat the [strict flight test](Docs/FlightTest.md#pull-request-smoke-test).
  Record actual device traffic, transfers, interruptions, lock-screen playback and
  accessibility on the [physical run sheet](Docs/FlightTest.md#physical-run-sheet).
- Check documentation links and examples and run `python3 scripts/check_adrs.py`.
  For catalog changes also run `scripts/starter-catalog verify`,
  `python3 -B scripts/discussion/test_snapshot.py` and
  `shasum -a 256 -c Data/CatalogRelease.sha256`.
- Keep changes scoped. Update user-facing documentation with behavior changes.
  Summarize what changed, tests run and any unverified device or network cases.
  Exclude personal data, signing settings, build products and generated vault state.
