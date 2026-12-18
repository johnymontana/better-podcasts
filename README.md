# Related Podcasts

A native SwiftUI podcast player for iPhone and iPad, built around one conversation, [Ask HN: Best podcasts of 2026?](https://news.ycombinator.com/item?id=50876124). Every show traces to the original post or a reply. Follow a recommendation back to its source, build a playlist and take it offline.

<p align="center">
  <a href="Docs/Screenshots/FirstRun.png"><img src="Docs/Screenshots/FirstRun.png" width="31%" alt="Home with two local shows, no downloaded audio and an empty queue"></a>
  <a href="Docs/Screenshots/Home.png"><img src="Docs/Screenshots/Home.png" width="31%" alt="A paused episode under Continue listening and two episodes in Up Next"></a>
  <a href="Docs/Screenshots/Discover.png"><img src="Docs/Screenshots/Discover.png" width="31%" alt="Acquired and Hardcore History with a link to two recommendations"></a>
</p>

**First visit · Returning listener · Shared recommendations.** On your first visit, open a show or choose **See all** for the full catalog. When you return, **Continue listening** puts the current episode first. Tap **Resume** to play or open the mini player to adjust speed, set a sleep timer or edit Up Next.

These [production screenshots](Docs/Journeys.md) use isolated simulator libraries. The first two show a two-show fixture and a returning test listener. Discover uses the reviewed recommendations with test listings. A new installation has no recordings, playback history or sample player.

[Run the app](#run) · [Player guide](Docs/PlayerGuide.md) · [Architecture](#architecture) · [Relate](#relate) · [Device checks](Docs/Delivery.md#evidence-and-sign-off)

## Run

1. Open [RelatedPodcasts.xcodeproj](RelatedPodcasts.xcodeproj) in Xcode 26 or later. The app targets iOS 17 or later and uses Swift 6 mode. Allow Swift Package Manager to resolve [Relate 1.6.0](https://github.com/relatedb/relate/releases/tag/v1.6.0) and download its binary framework.
2. Select **RelatedPodcasts**, choose an iPhone or iPad simulator, and press **⌘R**.
3. To run on your own device, select your development team under **Signing & Capabilities** and use a unique bundle identifier if required. The project has no signing team configured.

The project and shared scheme are included. If you change the target structure, edit `project.yml` and regenerate with `xcodegen generate`.

## Find your way around

Use **Home**, **Discover**, **Library** and **Search** to switch between activities. Each keeps your place. A wide [iPad with the reviewed pair and test listings](Docs/Screenshots/iPad.png) shows the list and detail beside the sidebar, with shortcuts to Offline and Up Next. On smaller screens use Home or Library to open Offline.

The gear on Home or Discover opens **Settings**. Choose **System**, **Light** or **Dark** for appearance. **About** explains how Relate connects recommendations and listening on the device. On-device answers start off.

## Offline discussion

Open **[Discover → Episodes mentioned on HN](Docs/PlayerGuide.md#episodes-mentioned-on-hn)** to browse confirmed mentions and possible matches before refreshing a feed. Tap a listing to save it or add it to Up Next. Under **From Hacker News**, choose a source to read the thread offline.

In **Discover → Recommended together**, tap either cover to open its show. Choose **See who recommended both** to find the two people who recommended **Acquired** and **Dan Carlin’s Hardcore History**. The same evidence is available on Acquired under **Also recommended**. Open item [50877348](https://news.ycombinator.com/item?id=50877348) to see the two positive mentions, its parent and its reply. The other contributor’s [post](https://news.ycombinator.com/item?id=50876509) is one tap away in the same list.

<p align="center">
  <a href="Docs/Screenshots/Recommendations.png"><img src="Docs/Screenshots/Recommendations.png" width="31%" alt="Two contributors recommended Acquired and Hardcore History, with their source item IDs"></a>
  <a href="Docs/Screenshots/Discussion.png"><img src="Docs/Screenshots/Discussion.png" width="31%" alt="Item 50877348 with a parent, a reply and positive show mentions"></a>
  <a href="Docs/Screenshots/Search.png"><img src="Docs/Screenshots/Search.png" width="31%" alt="Local results for Nvidia in Acquired episodes, marked Listing only"></a>
</p>

**Shared recommendations · Source thread · Local search.** The first two screens use reviewed post links with synthetic episode listings. Search uses two fictional Nvidia listings. The [December 15 snapshot](Data/Discussion/2026-12-15/Review.md) preserves 518 thread positions, 401 contributor IDs and 551 reviewed show links. Only the 273 positive links count toward recommendations. Contributor numbers apply within this snapshot. The original comment text and usernames stay on Hacker News. Opening the website requires a connection.

The review connects 59 posts to 98 episodes. It records 56 confirmed and 45 possible associations. Three episodes have two sources each. The starter includes 92 of the episodes. For example, item 50877348 identifies Acquired’s **How Visa built its payment network**, which you can save before refreshing. For six others you can inspect the source even though a listing is unavailable.

To try local search with publisher data, refresh a show while connected, then enable Offline mode and search for a phrase in its cached titles or notes. **Listing only** means the episode still needs audio. Open **Download options** to stay offline or explicitly reconnect and download.

## Take a playlist offline

1. Open **Library → New Playlist** and add episodes in listening order. To fit existing downloads into 30–180 minutes, choose **Build a mix**. You can exclude an episode from the preview, undo the exclusion or cancel without deleting a download.
2. In **Home → Offline → Prepare for a trip**, choose the playlist and inspect **Missing audio**. While connected, choose **Make available offline → Prepare now**. Check that the selected playlist shows every item ready, as in **2 of 2 ready** below.
3. Turn on **Offline mode**. Wait for **Network activity is paused**, then try **Search → On this device**. In **Filters** you can combine topics, a seed show and **Unfinished only**. Search for the seed by title or creator and tap **Done**.

<p align="center">
  <a href="Docs/Screenshots/Library.png"><img src="Docs/Screenshots/Library.png" width="31%" alt="Library with two downloads and the Island hopping playlist"></a>
  <a href="Docs/Screenshots/Partial.png"><img src="Docs/Screenshots/Partial.png" width="31%" alt="One of two playlist episodes downloaded and one missing"></a>
  <a href="Docs/Screenshots/Offline.png"><img src="Docs/Screenshots/Offline.png" width="31%" alt="Offline mode with the Island hopping playlist fully prepared"></a>
</p>

**Library · Missing audio · Available offline.** The production app uses two short test recordings here. The library total and the selected trip’s readiness can differ. Turning on Offline mode blocks new requests without downloading anything. See the [mix preview](Docs/Screenshots/Mix.png) with three separate local test clips, one excluded.

| Available on the device | When a connection helps |
| --- | --- |
| Browse [318 shows](BetterPodcasts/Resources/Catalog.json). The [starter import](StarterCatalog/README.md) adds 977 listings across 300 shows. | Refresh a show to get publisher titles, notes and new episodes. The other 18 shows need a first refresh for listings. |
| Follow shows, edit playlists, inspect recommendations and search indexed text. | Fetch artwork and publisher transcripts. Read the original posts on Hacker News. |
| Play verified downloads, resume a queue and read saved transcripts. | Stream or download audio. The app ships without recordings. |

See the [player guide](Docs/PlayerGuide.md) for recovery, mix selection, transcript timing and optional on-device features. No account or hosted database is required.

## Architecture

[![SwiftUI sends actions to AppModel, which coordinates repositories, on-device frameworks and media services. The app bundle seeds Relate. NetworkPolicy controls publisher access.](Docs/Diagrams/Architecture.svg)](Docs/Diagrams/Architecture.svg)

- **UI and state.** The [navigation shell](BetterPodcasts/BetterPodcastsApp.swift) keeps a path per destination and a single mini player. The [SwiftUI views](BetterPodcasts/Views/) share one [AppModel](BetterPodcasts/Model/AppModel.swift) on the main actor. [AppServices](BetterPodcasts/Services/AppServices.swift) selects the library, media directories and device capabilities before requests start.
- **Read locally, then refresh.** [EpisodeRepository](BetterPodcasts/Model/EpisodeRepository.swift) pages through local listings. [FeedRefresh](BetterPodcasts/Model/FeedRefresh.swift) checks the publisher when a show opens and keeps the last usable list on failure. [NetworkPolicy](BetterPodcasts/Services/NetworkPolicy.swift) blocks new requests and tracks work that must stop in Offline mode.
- **Playback and files.** [Playback](BetterPodcasts/Services/Playback.swift) drives AVPlayer and system controls. [Downloads](BetterPodcasts/Services/Downloads.swift) uses a background URLSession. Audio, pinned artwork and saved transcripts live in separate directories under Application Support. The app checks the file before advertising local playback.
- **Device capabilities.** Search, mixes and playback work without a model. On eligible iOS 26+ devices, listeners can opt into [Foundation Models](BetterPodcasts/Services/LocalModel.swift) to select a local excerpt. [Speech transcription](Docs/PlayerGuide.md#on-device-transcription-evaluation) and semantic ranking have separate Debug evaluations. [Hardware reviews](Docs/Delivery.md#evidence-and-sign-off) remain open.

## Relate

[Relate 1.6.0](https://github.com/relatedb/relate/releases/tag/v1.6.0) runs inside the app. [LibraryStore](BetterPodcasts/Model/LibraryStore.swift) opens `BetterPodcasts.rl` in Application Support. The same graph connects the discussion, publisher data and listening history, so a query can follow a recommendation to an episode in your own queue.

[![Circular nodes show the stored Relate model. HN users write posts that mention podcasts. Podcasts publish episodes, which link to topics, credited people and passages. Playlists contain ordered episodes.](Docs/Diagrams/RelateGraph.svg)](Docs/Diagrams/RelateGraph.svg)

**From a recommendation to its evidence.** A `Post` represents the story or a reply. `MENTIONS.stance` records the reviewed classification. Each `EPISODE_MENTION` records certainty and availability. Only 53 confirmed associations with exact listings create `VERIFIED_FOR` and `REFERS_TO` links. Episodes without an association fall back to the show’s source. The three circles below the divider are records the app reads by property.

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

Use **⌘U** in the production scheme. The [default checks](Docs/CI.md) use isolated libraries, local feeds and silent audio. [Live publisher checks](Docs/CI.md#live-publishers) are opt-in. Start physical testing with the [flight run sheet](Docs/FlightTest.md#physical-run-sheet).

- [Engineering practices](AGENTS.md) and [delivery guide](Docs/Delivery.md) map the six milestones to implementation and release checks.
- [Postcard mockup](DesignSpike/README.md) and [listener stories](DesignSpike/UserStories.md) describe the design target. Run the [RelatedPodcastsDesign scheme](DesignSpike/RelatedPodcastsDesign.xcodeproj) for simulated journeys. See the [phone and tablet comparison](Docs/Journeys.md) for production evidence and remaining checks.
- [Architecture decisions](Docs/adr/) record the accepted contracts. The [original offline discovery plan](Docs/OfflineDiscovery.md) preserves the research that informed them.
