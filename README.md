# Better Podcasts

A SwiftUI podcast player for iPhone and iPad, built around [Ask HN: Best podcasts of 2026?](https://news.ycombinator.com/item?id=50876124). Browse 324 shows from the original post and its replies, then open a show to read the recommendation or play its current public feed.

<p>
  <img src="Docs/Browse.png" width="30%" alt="Browse, showing the Ask HN spotlight and topic filters">
  <img src="Docs/Episodes.png" width="30%" alt="Acquired episode list with playback and download controls">
  <img src="Docs/Player.png" width="30%" alt="Now Playing with elapsed time and audio controls">
</p>

## Design prototype

Explore the [Postcard mockup](DesignSpike/README.md), [listener stories](DesignSpike/UserStories.md) and [screen gallery](DesignSpike/Previews/). Open [BetterPodcastsDesign.xcodeproj](DesignSpike/BetterPodcastsDesign.xcodeproj) to try the planned flows with sample data. The prototype runs separately from the player.

## Run

1. Open `BetterPodcasts.xcodeproj` in Xcode 26 or later. The app targets iOS 17 or later and uses Swift 6 mode. Allow Swift Package Manager to resolve [Relate 1.6.0](https://github.com/relatedb/relate/releases/tag/v1.6.0) and download its binary framework.
2. Select **BetterPodcasts**, choose an iPhone or iPad simulator, and press **⌘R**.
3. To run on your own device, select your development team under **Signing & Capabilities** and use a unique bundle identifier if required. The project has no signing team configured.

The project and shared scheme are included. If you change the target structure, edit `project.yml` and regenerate with `xcodegen generate`.

## Listen

- **Browse** filters by topic and searches titles and creators. Use the sliders button to switch layouts or sort by title. Open a show to search episodes, filter unplayed items, change the order, or pull to refresh.
- **Library** holds followed shows, saved episodes, history, and Up Next. Tap the ellipsis on an episode to save it, mark it played, or choose **Play Next** or **Play Last**.
- **Playlists** lets you create, rename, reorder, shuffle, and delete lists. On an episode, use **Add to Playlist** to select a list or make one. Playing a list replaces Up Next with the remaining episodes. Use **Edit** to change the order or remove entries.
- **Downloads** shows transfers and offline episodes. Tap the down arrow on an episode to start a transfer. Tap the progress circle to cancel, or the checkmark to remove a completed file.
- Tap the mini player for scrubbing, 15-second rewind, 30-second skip, playback speed, AirPlay, the sleep timer, and the queue. The app restores the last unfinished episode paused.

## Data and storage

[Catalog.json](BetterPodcasts/Resources/Catalog.json) is a curated snapshot of the December 14, 2026 discussion, including nested replies. Each record has a stable ID, display title, creator, manually assigned topic, artwork URL, feed URL, and a Hacker News post or comment ID. Public feeds and artwork were resolved using the Apple podcast directory and publisher sites. The featured order is editorial. The app has no open directory search or arbitrary feed import.

The catalog omits ambiguous titles, video-only channels and shows without a verified public audio feed. Some publishers limit their free archives or use one feed for multiple seasons. New discussion comments require an updated catalog. New episodes come directly from publishers when a show opens. The first fetch of audio, episode listings and cover art needs connectivity. Previously downloaded episodes remain playable offline.

[LibraryStore.swift](BetterPodcasts/Model/LibraryStore.swift) uses the native Relate Swift package. The database lives in Application Support at `BetterPodcasts.rl`. A catalog hash controls upserts. Podcast nodes publish episode nodes, ordered playlist relationships reference those episodes, and a player node retains the current episode ID and speed. A reserved playlist stores the queue. The app commits edits transactionally and saves listening progress periodically, on seek, pause, episode changes and backgrounding.

The first launch after upgrading marks existing entries as listener activity in small batches. A restart continues unfinished work. The app keeps saved episodes, playlists, queue order and resume positions, even when a show leaves Browse. Cached listings alone never enter History. If the library needs a newer app, update Better Podcasts and try again. The app leaves the library in place.

The app uses AVPlayer and the system media controls for playback. A background URLSession saves audio files under Application Support/Downloads, excluded from backups. The library reconciles download state against those files on startup. The artwork cache is disposable. No app account, server, or database service is required.

## Tests

See the [pull request checks](Docs/CI.md) for the default simulator run, pinned tools and local verification commands.

Use **⌘U** to run the parser, Relate persistence, and navigation tests. The UI tests launch with an isolated library. Set the test environment variable `BP_LIVE_TESTS=1` to include the publisher-dependent tests. With an installed iPhone 17 Pro simulator, run the full suite from the project directory using

```sh
TEST_RUNNER_BP_LIVE_TESTS=1 xcodebuild \
  -project BetterPodcasts.xcodeproj -scheme BetterPodcasts \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -parallel-testing-enabled NO test
```

The live tests use muted playback. They check a short download from The History of Rome and a playlist created from Acquired, including an app relaunch. Physical-device verification is still recommended for lock-screen controls, interruptions and background transfers.

For the [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume) and [D1](DesignSpike/UserStories.md#d1-browse-the-local-catalog) upgrade check, run [LibraryStoreTests](BetterPodcastsTests/LibraryStoreTests.swift) with `-only-testing:BetterPodcastsTests/LibraryStoreTests`. To repeat the check on screen, call `LegacyLibraryFixture.write(to:)` from a hosted test with a new `URL.temporaryDirectory` path named `<UUID>.rl`. Launch the debug app with that UUID in `BP_TEST_LIBRARY`. Check Saved for Second, History for First then Second, and Up Next for Third then Second. Open the mini player and confirm First is paused at 0:23 and 1.25× after relaunch. The test compares the exact 23.125-second value in storage. The fixture’s show stays in Following and the Road playlist, outside Browse.

## Contributing

The [implementation guide](Docs/Delivery.md) maps the six [GitHub milestones](https://github.com/johnymontana/better-podcasts/milestones) to their issues, design targets and release checks.

Start with [AGENTS.md](AGENTS.md) for engineering practices. Read the [architecture decisions](Docs/adr/) on GitHub or [query the Markdown vault](Docs/adr-vault.md) locally with Relate. Run `python3 scripts/check_adrs.py` after changing a decision or the vault schema. The [offline discovery plan](Docs/OfflineDiscovery.md) describes proposed work.
