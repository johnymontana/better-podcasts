<p align="center">
  <img src="Shared/Identity/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="80" height="80" alt="">
</p>

<h1 align="center">Related Podcasts</h1>

<p align="center">
  An offline-first podcast player for iPhone and iPad.<br>
  Find shows recommended together on Hacker News and build a mix for the ride home.
</p>

<p align="center">
  <a href="#run">Run in Xcode</a> ·
  <a href="Docs/Showcase/README.md">Screenshot tour</a> ·
  <a href="Docs/PlayerGuide.md">Player guide</a> ·
  <a href="#relate">Explore the graph</a> ·
  <a href="Docs/README.md">All docs</a>
</p>

<p align="center">
  <a href="Docs/Showcase/Discover.png"><img src="Docs/Showcase/Discover.png" width="31%" alt="Discover connects Acquired and Hardcore History above a row of show covers"></a>
  <a href="Docs/Showcase/NowPlaying.png"><img src="Docs/Showcase/NowPlaying.png" width="31%" alt="Now Playing in dark mode with Acquired artwork, a waveform, speed controls, Transcript and Up Next"></a>
  <a href="Docs/Showcase/Offline.png"><img src="Docs/Showcase/Offline.png" width="31%" alt="Offline mode with all three Up Next episodes ready and Archie beside the confirmation"></a>
</p>

*Discover · Now Playing · Offline* — iPhone 17 Pro Simulator. The [tour](Docs/Showcase/README.md#about-these-screenshots) uses the reviewed catalog, cached artwork, staged listening activity and silent test recordings.

Every show traces back to the [2026 Ask HN podcast discussion](https://news.ycombinator.com/item?id=50876124). [Relate](#relate) connects the recommendations, episode listings and your library on the device. No account or database server is required.

**SwiftUI** · **iOS 17+** · [Architecture](#architecture) · [Contribute](CONTRIBUTING.md)

## Offline discussion

**What do Acquired and Dan Carlin’s Hardcore History have in common?** Two people recommended both. In **Discover → Recommended together**, tap either cover to explore the show, or choose **See who recommended both** to follow the evidence.

In the app, choose **Contributor 7** to inspect [item 50877348](https://news.ycombinator.com/item?id=50877348). You can move up to the [parent comment](https://news.ycombinator.com/item?id=50876509), follow a reply or save the Acquired episode **How Visa built its payment network**. On a wide iPad, the pair stays in view as you explore the thread.

[![Dark iPad layout with the sidebar, two connected covers in Discover and the selected Hacker News item beside them, including the Visa episode and a reply](Docs/Showcase/Discussion-iPad.png)](Docs/Showcase/Discussion-iPad.png)

*The iPad Pro Simulator shows the reviewed discussion with cached covers. The [offline reader](Docs/PlayerGuide.md#offline-discussion) keeps contributor numbers, relationships and episode matches. Original usernames and comment text stay on Hacker News.*

## Find your way around

| Open | Try this |
| --- | --- |
| **Home** | Pick a show on your first visit. Later, use **Continue listening** to resume an unfinished episode or open the mini player to change speed, set a sleep timer or edit Up Next. |
| **Discover** | Browse the catalog or open [Episodes mentioned on HN](Docs/PlayerGuide.md#episodes-mentioned-on-hn). See which links are confirmed, which are possible and which still lack a listing. |
| **Library** | Organize your queue, playlists and saved episodes. Open [Guests](Docs/PlayerGuide.md#guest-coverage) to find people explicitly credited on two or more shows you follow. |
| **Search** | Find a phrase in cached notes or a [saved transcript](Docs/PlayerGuide.md#read-and-seek). Jump to a passage when its timing is verified against the local recording. |

Each destination keeps your place. The iPad sidebar also opens Offline and Up Next. In **Home → Settings**, choose **System**, **Light** or **Dark**. **About** explains the role of Relate.

## Take a playlist offline

1. **Build a mix.** In **Library → Build a mix**, choose 30–180 minutes. The preview fits unfinished listening time at your playback speed. Exclude an episode without deleting it, then save the mix as a playlist. You can also [make a playlist by hand](Docs/PlayerGuide.md#library-playlists-and-mixes).
2. **Check the trip.** Open **Home → Offline → Prepare for a trip**. Select Up Next, a playlist or a show. While connected, choose **Make available offline → Prepare now**. Wait for **Available offline** on that selection.
3. **Disconnect.** Turn on **Offline mode** and wait for **Network activity is paused**. Use **Search → On this device** to show only verified downloads. This filter works independently of Offline mode.

[See a mix for a 90-minute ride](Docs/Showcase/README.md#build-a-mix) · [Recover a missing download](Docs/PlayerGuide.md#downloads-and-trips) · [Check what counts as ready](Docs/MediaDownloads.md#trip-preparation)

### What comes with the app?

The app starts with [318 shows](BetterPodcasts/Resources/Catalog.json) and **no audio or listening history**. The [starter catalog](StarterCatalog/README.md) adds 977 listings across 300 shows locally. The other 18 need a first refresh. **Listing only** means you can inspect and save the episode before downloading it.

Connect to refresh publisher titles and notes, fetch artwork and transcripts, stream or download audio, or visit Hacker News. Saved text, playlists, verified downloads and the [reviewed discussion](Data/Discussion/2026-12-15/Review.md) work offline. Search, mixes and playback work without a model. [On-device answers](Docs/PlayerGuide.md#on-device-answers) start off.

## Run

1. Open [RelatedPodcasts.xcodeproj](RelatedPodcasts.xcodeproj) in Xcode 26 or later. The app targets iOS 17 or later and uses Swift 6 mode. Allow Swift Package Manager to resolve [Relate 1.6.0](https://github.com/relatedb/relate/releases/tag/v1.6.0) and download its binary framework.
2. Select **RelatedPodcasts**, choose an iPhone or iPad simulator, and press **⌘R**.
3. To run on your own device, select your development team under **Signing & Capabilities** and use a unique bundle identifier if required. The project has no signing team configured.

The project and shared scheme are included. If you change the target structure, edit `project.yml` and regenerate with `xcodegen generate`.

Upgrading an existing installation? Keep its signing identity and bundle identifier. [PR #75](https://github.com/johnymontana/better-podcasts/pull/75) renamed the projects, schemes and targets while preserving `com.johnymontana.BetterPodcasts`, the source directories and `BetterPodcasts.rl`.

## Architecture

[![SwiftUI sends actions to AppModel, which coordinates repositories, on-device frameworks and media services. The app bundle seeds Relate. NetworkPolicy controls publisher access.](Docs/Diagrams/Architecture.svg)](Docs/Diagrams/Architecture.svg)

- **UI and state.** The [navigation shell](BetterPodcasts/BetterPodcastsApp.swift) keeps a path per destination and a single mini player. The [SwiftUI views](BetterPodcasts/Views/) share one [AppModel](BetterPodcasts/Model/AppModel.swift) on the main actor. [AppServices](BetterPodcasts/Services/AppServices.swift) selects the library, media directories and device capabilities before requests start.
- **Read locally, then refresh.** [EpisodeRepository](BetterPodcasts/Model/EpisodeRepository.swift) pages through local listings. [FeedRefresh](BetterPodcasts/Model/FeedRefresh.swift) checks the publisher when a show opens and keeps the last usable list on failure. [NetworkPolicy](BetterPodcasts/Services/NetworkPolicy.swift) blocks new requests and tracks work that must stop in Offline mode.
- **Playback and files.** [Playback](BetterPodcasts/Services/Playback.swift) drives AVPlayer and system controls. [Downloads](BetterPodcasts/Services/Downloads.swift) uses a background URLSession. Audio, pinned artwork and saved transcripts live in separate directories under Application Support. The app checks the file before advertising local playback.
- **Device capabilities.** Search, mixes and playback work without a model. On eligible iOS 26+ devices, listeners can opt into [Foundation Models](BetterPodcasts/Services/LocalModel.swift) to select a local excerpt. [Speech transcription](Docs/PlayerGuide.md#on-device-transcription-evaluation) and semantic ranking have separate Debug evaluations. [Hardware reviews](Docs/Delivery.md#evidence-and-sign-off) remain open.

## Relate

[Relate 1.6.0](https://github.com/relatedb/relate/releases/tag/v1.6.0) runs inside the app. [LibraryStore](BetterPodcasts/Model/LibraryStore.swift) opens `BetterPodcasts.rl` in Application Support. The same graph connects the discussion, publisher data and listening history, so a query can follow a recommendation to an episode in your own queue.

[![Circular nodes show the stored Relate model. HN users write posts that mention podcasts. Podcasts publish episodes, which link to topics, credited people and passages. Playlists contain ordered episodes.](Docs/Diagrams/RelateGraph.svg)](Docs/Diagrams/RelateGraph.svg)

The [December 15 review](Data/Discussion/2026-12-15/Review.md) connects **401 contributors** to **518 thread positions**. The graph keeps two kinds of evidence.

- **Shows.** A `Post` represents the story or a reply. `MENTIONS.stance` records the classification. Only 273 of the 551 show links count as positive recommendations.
- **Episodes.** Each `EPISODE_MENTION` records certainty and availability. Of 98 distinct episodes, 92 have starter listings. Only 53 confirmed associations with exact listings create `VERIFIED_FOR` and `REFERS_TO` links. Episodes without an association fall back to the show’s source.

### Which other shows did the same people recommend?

This shorter version of the [recommendation query](BetterPodcasts/Model/DiscussionRepository.swift) returns counts. Bind `$showID` to the string `"1050462261"` for Acquired. The production query also collects the source post IDs for **See who recommended both**.

```cypher
MATCH (s:Player), (seed:Podcast {id: $showID})<-[:MENTIONS {stance: 'positive'}]-
      (a:Post)<-[:WROTE]-(u:HNUser)
WHERE seed.catalog = s.catalog AND a.revision = s.discussion
WITH DISTINCT u, seed, s
MATCH (u)-[:WROTE]->(b:Post)-[:MENTIONS {stance: 'positive'}]->(p:Podcast)
WHERE p.catalog = s.catalog AND b.revision = s.discussion AND p.id <> seed.id
RETURN p.id AS id, p.title AS title, count(DISTINCT u) AS supporters
ORDER BY supporters DESC, id
LIMIT 10
```

The two `MATCH` clauses let a single post support both shows. `DISTINCT` counts a contributor once even if they repeat a recommendation. The active catalog and discussion revisions keep withdrawn sources out of the result. With the bundled data, **Dan Carlin’s Hardcore History** has two supporters. **Syntax**, **Lex Fridman Podcast**, **My First Million** and **Tatort Kunst** each have one.

### Library, discovery and search

| Listener action | What Relate does |
| --- | --- |
| Save, queue and resume | [FeedClient](BetterPodcasts/Services/FeedClient.swift) hashes the show ID with the publisher GUID or audio URL. [LibraryStore](BetterPodcasts/Model/LibraryStore.swift) binds Swift values through typed Cypher interpolation and commits related edits in one `db.write`. The `queue` playlist uses `CONTAINS.ordinal`. Progress belongs to the episode and the player retains the current ID and speed. |
| Explore topics and guests | [Topic queries](BetterPodcasts/Model/Topics.swift) prefer an episode’s reviewed category and fall back to the show’s category. [Guest queries](BetterPodcasts/Model/GuestCredits.swift) follow `FEATURES` to a person with an explicit credit and stable identity across followed shows. |
| Search offline | [Full-text indexes](BetterPodcasts/Model/SearchRepository.swift) cover shows, episode titles and notes, searchable passages and approved mention text. This snapshot contains no comment excerpts. [IndexJob](BetterPodcasts/Model/IndexJob.swift) records a stage and cursor so interrupted work can resume. |
| Evaluate semantic search | The [Debug experiment](BetterPodcasts/Model/HybridSearch.swift) combines keyword, graph and vector rankings. [EnglishVector](BetterPodcasts/Model/EmbeddingIndex.swift) stores a vector keyed by passage ID or by `topic:<id>` for a reviewed topic. Relate searches a 512-dimensional cosine index. The default player uses keyword and graph results. See the [device comparison](Docs/RankingEvaluation.md). |

Relate also reads the repository’s [Markdown decision vault](Docs/adr-vault.md) from the command line. The vault stays outside the app and contains no listener data.

## Tests and contributing

Use **⌘U** in the production scheme for [isolated tests](Docs/CI.md#isolated-player-tests) with temporary libraries, local feeds and silent audio. The two [live publisher tests](Docs/CI.md#live-publishers) are opt-in.

- [Contributing guide](CONTRIBUTING.md) · [Engineering practices](AGENTS.md) · [Current work](Docs/Delivery.md) · [Architecture decisions](Docs/adr-vault.md#current-decisions)
- [Postcard design study](DesignSpike/README.md) · [Listener stories](DesignSpike/UserStories.md) · [Production comparison](Docs/Journeys.md)
- [Run CI locally](Docs/CI.md#run-locally) · [Physical flight test](Docs/FlightTest.md#physical-run-sheet) · [Five release reviews](Docs/Delivery.md#evidence-and-sign-off)
