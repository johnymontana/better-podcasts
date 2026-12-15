# Better Podcasts

A SwiftUI podcast player for iPhone and iPad, built around [Ask HN: Best podcasts of 2026?](https://news.ycombinator.com/item?id=50876124). Browse [318 shows](Data/Discussion/2026-12-14/Review.md) from the original post and its replies, then open a show to trace its source or play its current public feed.

These screenshots show the earlier Browse navigation. See [Listen](#listen) for current tab names.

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

- **Discover → From Hacker News** opens a selection from the local catalog. Touch and hold a cover to follow a show or play its latest episode. **See all** opens every active show. Search by title, creator or topic, filter by topic, or use the sliders to change layout and sort order. The gear on Discover opens Settings.
- **New episodes** lists cached episodes across shows, newest first. Choose a topic to narrow the list. Reviewed publisher categories take precedence over the show topic. If none match the reviewed list, the episode inherits the show topic. A refresh keeps your choice even if its last match disappears. Tap **Show all episodes** to clear the filter. Tap an episode to read its description, check the date, remaining time and download status, or save it. Tap a show to search episodes, filter unplayed items, change the order or pull to refresh.
- **Library** shows Following, Up Next, Saved episodes, History, Guests and playlists. Tap the ellipsis on an episode to save it, mark it played, or choose **Play Next** or **Play Last**.
- Use **New Playlist** in Library or **Add to Playlist** on an episode. In a playlist, choose **Add episodes** to search local episode and show titles. Select episodes in the order you want, then tap **Add**. Cancel discards the selection. Use **More episodes** to see the next page.
- Choose **Edit** to drag episodes, move them with the arrows or remove them. Playlist options include Rename and Delete Playlist. Deleting a playlist releases its offline pin. Manual downloads, other pins, listening history and other lists stay. Use **Play** or **Shuffle** in Library or on a prepared playlist in Offline. Confirm before replacing a nonempty Up Next. For Play and Shuffle, the queue changes only when playback starts. If saving fails, the last saved library reappears. Check device storage and choose **Retry** or discard the changes.
- Choose **Library → Build a mix** to fit downloads into 30–180 minutes at your current speed. Pick one or more topics and keep **Unfinished only** on to skip replays. Review the order, listening time and unused time. **Save as playlist** asks for a new name. **Replace Up Next** asks before changing the queue. Neither starts playback. Cancel preserves both lists. See [how the mix fits](#time-limited-mixes).
- Switch on **Offline mode** in **Offline** or **Discover → Settings**. The choice survives relaunch. The app blocks new requests immediately. Wait for “Network activity is paused” while the app stops streams and pauses transfers. Downloaded audio keeps playing. Cached listings, artwork and discussions remain available. Uncached covers show the first letter of the title.
- A failed start keeps the previous episode, your place and Up Next. Choose **Retry** to check the audio again with the same playlist order. **Skip** removes the unavailable item from Up Next and tries the next one. An unplayed attempt stays out of History. See [queue recovery](Docs/MediaDownloads.md#queue-recovery).
- If audio is missing, choose **Stay offline** to keep your queue and position or **Turn off and download** to reconnect. Turning off Offline mode also resumes pending downloads unless canceled. Press Play to restart a stream. See the [offline checks](Docs/MediaDownloads.md#offline-mode).
- **Offline → Prepare for a trip** lets you choose Up Next, a playlist or the newest 1–20 episodes of a show. You can also choose **Make available offline** from the list or show. Review the count, missing audio, space estimate and free storage. Tap **Make available offline → Prepare now** to pin the selection. Downloads can use cellular data if iOS allows it.
- **Ready to play** counts each verified file once. Listening time uses unfinished audio remaining at your current speed. Unknown durations are listed separately. **Last sync** marks the last confirmed check of the selection. Covers and speech assets are optional. The app keeps one [show thumbnail](Docs/MediaDownloads.md#offline-artwork) for downloaded episodes when available. The same cover appears in Discover, Offline, the player and system media controls.
- **Cancel preparation** keeps completed files. Use **Retry missing items** after freeing space or reconnecting. **Remove pin** releases this selection. Editing out an episode releases its pin, too. New members and changes to a show's window need confirmation. See the [trip checks](Docs/MediaDownloads.md#trip-preparation).
- **Offline** shows transfers and downloaded episodes. Tap the down arrow on an episode to start a transfer. Tap the progress circle to cancel, or the checkmark to review what uses a file. Release the last pin to remove it. The checkmark appears after the audio passes verification. If a file is missing, tap the arrow to download it again.
- Open **Library → Guests** to find a guest credited on two or more shows you follow. Choose a name to see the shows, episode links and publisher credits offline. Search for a credited name or open the **Guest spotlight** in Search. The spotlight appears only when there’s a match.
- **Offline → Prepare for a trip → Notes for search** prepares cached notes locally. Tap **Prepare now** to prioritize the current selection, downloads and saved episodes. Stop or resume independently of audio. Preparation pauses during playback, in Low Power Mode or when the device gets hot. You can still search while it waits. See the [notes preparation checks](Docs/NotePreparation.md).
- **Search** finds shows and creators, cached episode titles, phrases in show notes, saved transcripts and approved Hacker News excerpts. Tap a topic to narrow the results. Choose **All topics** or **Clear topic** to reset. Tap a show, episode or comment to open it. **Listing only** means there’s no verified audio on the device. Switching tabs keeps your query and the screen you opened in each tab.
- Select **On this device** in Search, Discover’s New episodes or a show's Episodes to see only verified downloads there. **All results** restores cached listings. Neither choice changes Offline mode. In Offline mode you can read a listing and open its sources even when the audio is missing.
- In **Search**, tap **Build a 90-minute mix** or try “45 minutes on payment networks, downloaded only, excluding finished episodes”. Check the phrase, time, topics, show and completion before tapping **Preview mix**. Add “15 minutes each” to limit individual episodes too. Choose **Search without a mix** to apply just the episode filters. If a request is unclear, edit it or explicitly choose **Use only the filters shown**. A ready model can suggest how to split a phrase when you ask. All controls work with answers off. See [intent checks](Docs/CI.md#listening-requests).
- In **Search → Filters**, choose a seed show to favor episodes of shows recommended by the same people. Enable **Require shared recommendation** to require a positive endorsement of both. Open **See who recommended both** to read the evidence. **Unfinished only** and **Limit time per episode** narrow the list further. A time limit uses the unplayed portion at your current speed and excludes unknown durations. **Clear filters** keeps your search phrase.
- Choose **More like this** from an episode or its ellipsis menu. Open **Shared topic** to see which topics came from the show or the publisher’s episode tags. When reviewed recommendations are available, tap **See who recommended both** for the posts. Choose **On this device** to keep verified downloads. If none match, **Search all results** keeps your other filters and includes listings without audio. See the [similar episode checks](Docs/CI.md#similar-episodes).
- **On-device answers** starts off. Enable it in Discover → Settings or Search to check Apple Intelligence readiness on iOS 26 or later. Choose **Why do people like Acquired?** or type “Where do they discuss …?” with a phrase from your library. Read the available sources before asking. The December snapshot has no approved discussion text. You can still open the thread and search cached episode notes and saved transcripts. See the [device and fixture checks](Docs/CI.md#on-device-answers).
- With a ready model, tap **Ask on this device** to select an exact excerpt. Open the card to check the post and replies, episode notes or highlighted passage. The reader offers playback only with matching verified audio. Other excerpts stay available if the model declines or can’t support an answer. Cancel or switch off to discard the selection. The app never requests a model download or sends the question to a server. See the [citation checks](Docs/CI.md#local-citations).
- For the unfiltered **Why do people like …?** show question, the app can remember which reviewed post it selected. It checks the sources again when you repeat the question. **Discover → Settings → Clear summaries** removes these references and cancels any pending request. Downloads, listening positions and playlists stay intact. Custom questions, filter suggestions, mixes and transcript text stay out of the [summary cache](Docs/CI.md#generation-limits).
- In episode details choose a language and **Save text for offline reading** when the publisher offers a transcript. Open **Read transcript** or **Now Playing → Transcript** to read without downloading the audio. If the save fails, choose **Retry**. **Replace saved text** keeps one language per episode. Confirm **Remove saved text → Remove text** to delete the copy. Your audio, playlists and place stay intact. Without a track, the reader shows notes and a publisher chapter link when available.
- Search for a phrase in saved text and open a **Transcripts** result to see the highlighted words. **On this device** requires downloaded audio. Tap a play icon beside a timestamp to start there. When the app can’t verify the timing, the text stays readable. An ad can move a passage even if the running time stays the same.
- Start an episode to show the mini player. Play, pause or skip forward 30 seconds from any tab.
- Tap the mini player’s title for **Now Playing**. Drag the waveform or adjust Playback position with VoiceOver. Rewind 15 seconds, skip forward 30, change speed, choose audio output or set a sleep timer. The timer follows the episode across pause and resume. Starting another episode cancels it. On relaunch, press Play to resume. Scrubbing requires loaded, seekable audio with a known duration.
- **Now Playing → Up Next** and **Library → Up Next** share the same queue. The current episode appears separately. Choose **Edit** to move or remove pending episodes, or **Queue options → Clear Queue** to confirm clearing them. See the [player checks](Docs/MediaDownloads.md#player-controls).

## Data and storage

[Catalog.json](BetterPodcasts/Resources/Catalog.json) is a curated snapshot of the December 14, 2026 discussion, including nested replies. Each record has a stable ID, display title, creator, manually assigned topic, artwork URL, feed URL, and a Hacker News post or comment ID. Public feeds and artwork were resolved using the Apple podcast directory and publisher sites. The featured order is editorial. The app has no open directory search or arbitrary feed import.

The catalog omits ambiguous titles, video-only channels and shows without a verified public audio feed. Some publishers limit their free archives or use one feed for multiple seasons. New discussion comments require an updated catalog. Opening a show displays local listings before checking its publisher. A dated snapshot describes the listing. Only a completed local download earns the download checkmark. Cover art, publisher refresh and the first audio transfer need connectivity. If a refresh fails, you can still open cached episodes and retry.

[LibraryStore.swift](BetterPodcasts/Model/LibraryStore.swift) uses the native Relate Swift package. The database lives in Application Support at `BetterPodcasts.rl`. A catalog hash controls upserts. Podcast nodes publish episode nodes, ordered playlist relationships reference those episodes, and a player node retains the current episode ID and speed. A reserved playlist stores the queue. The app commits edits transactionally and saves listening progress periodically, on seek, pause, episode changes and backgrounding.

The first launch after upgrading marks existing entries as listener activity in small batches. A restart continues unfinished work. The app keeps saved episodes, playlists, queue order and resume positions, even when a show leaves Discover. Cached listings alone never enter History. If the library needs a newer app, update Better Podcasts and try again. The app leaves the library in place.

The app uses AVPlayer and the system media controls for playback. A background URLSession saves audio files under Application Support/Downloads, excluded from backups. The app checks local files on startup and before use. It preserves manual downloads on upgrade and keeps listening progress if a file goes missing. A local SHA-256 digest identifies the verified audio revision. Ordinary artwork in Caches is disposable. Prepared thumbnails live separately under Application Support/PinnedArtwork, excluded from backups. Removing the last download for a show releases its thumbnail. No app account, server, or database service is required.

### Publisher text

The reader prefers timed WebVTT or SubRip in the chosen language and accepts plain text when no supported timed track is listed. Save requires a connection. Each UTF-8 document can be up to 2 MiB. The app keeps it in Application Support/Transcripts, excluded from backups. Removing an audio download keeps the text. Search indexes saved text locally, sharing up to 10,000 passages with episode notes. Long documents may have partial search coverage. Use **Offline → Prepare for a trip → Notes for search** after a pause to continue indexing. Playback requires independent evidence matching the saved text and the exact audio. Among publisher tracks only the reviewed test pair has that evidence so far. Ordinary publisher timestamps are reading references. See the [storage decision](Docs/adr/0023-publisher-transcripts.md), [reader checks](Docs/CI.md#publisher-transcripts) and [passage checks](Docs/CI.md#transcript-search-and-playback).

### On-device transcription evaluation

Individual and bulk transcription are both off by default pending [hardware review](Docs/CI.md#single-download-hardware-check-for-29). On an eligible iOS 26+ device, set `BP_EVALUATE_SPEECH=1` in a Debug build to try one download. In **Offline → Prepare for a trip**, check the speech language and choose **Install language** while connected if needed. iOS manages these assets separately from Apple Intelligence.

Open **Offline → On this device → episode → Transcript → Transcribe on this device** when there’s no usable publisher track. Only the selected recording is analyzed locally. Leave the app open and pause playback. Starting playback, choosing **Cancel** or backgrounding pauses transcription and keeps a private draft of finalized passages. If space is low, free storage before retrying. Choose **Resume transcription** with the same language and audio. Search the completed text and tap a timed passage to play it. Check automated text against the recording. Changing the recording disables old jumps. See the [speech decision](Docs/adr/0028-local-speech.md).

## Offline discussion

Choose **From Hacker News → Read discussion** on a show or episode. Open a parent or reply to follow the conversation and use Back to retrace your steps. This works offline. **Open item on Hacker News** opens the website and requires a connection.

The [December snapshot](Data/Discussion/README.md) includes the original story and 454 reply positions. Contributor numbers group posts by author within that snapshot. The 518 reviewed show links include 261 positive mentions. Comment text, usernames and unverified episode links stay out of the app. The reader keeps missing positions so you can still reach their replies. A mention alone does not imply a recommendation.

On a show, scroll past the episodes to **Also recommended**. A person counts once if they recommended both shows, even in one comment. Tap a show to open it or choose **See who recommended both** to inspect the source items and their classifications offline. In the [December snapshot](Data/Discussion/README.md), two contributors recommended both Acquired and Hardcore History. Open the original comments on Hacker News when connected. The [shared recommendation checks](Docs/CI.md#shared-recommendations) use separate test data.

**Show only** on episode details points to the show's source. **This episode** requires independent verification and a matching local episode. The [discussion decision](Docs/adr/0009-discussion.md) describes publication and withdrawal. See the [offline thread checks](Docs/CI.md#offline-discussion) for reviewed examples using test data.

[Optional sentence embeddings](Docs/NotePreparation.md#optional-sentence-embeddings) are available for local evaluation in Debug builds. Search still uses keyword and graph results by default.

The [local search index](Docs/adr/0012-local-text-search.md) covers the first 512 characters of each episode title and 4,096 characters of its notes. While it prepares, you can still find shows by name or creator. No model or search service is required. The December snapshot has no approved excerpts to search. An exact show name still links to its source position. See the [Search checks](Docs/CI.md#offline-text-search) for the test library with excerpts.

## Guest coverage

In **Library → Guests**, check how many cached episodes on followed shows include an explicit guest role and a stable profile link or identifier. Open a show while connected to refresh its feed. A short feed can leave older credits in the cache. Unfollowing a show removes its appearances from results.

A name in the notes or a show-level credit can’t establish a guest appearance. None of the [114 initially sampled episodes](Docs/DiscoveryLab/feed-coverage.json) listed an explicit guest role. See the [identity rules](Docs/adr/0017-guest-credits.md) and [guest checks](Docs/CI.md#verified-guests) for a local example with two credits.

## Cached episodes

Debug and Release builds include a [dated starter catalog](StarterCatalog/README.md) with 897 listings for 300 of the 318 shows. The first offline page becomes available when the final local import batch publishes the snapshot. Discover and existing Library entries remain available during preparation. An upgrade keeps the last complete snapshot visible while its replacement loads. An interruption resumes at the last committed offset. A show missing from the snapshot can still show episodes from your library. Otherwise the app explains how to check the feed.

The [approved snapshot](Data/Discussion/2026-12-14/Review.md) uses generated labels until a publisher refresh provides episode titles. Download the audio before listening offline.

Discover and Library can use `AppModel.episodes`, an [EpisodeRepository](BetterPodcasts/Model/EpisodeRepository.swift) sharing the library database. Call `page(showID:after:limit:)` for a show or `discover(topicID:after:limit:)` for active shows with the previous page’s `next` cursor. The latter checks the current catalog and topic before paging. Both order ties by ID and place undated entries last. Restart from page one on `ExpiredCursor`. Use `latest(showID:)` for Play latest and `episode(id:)` for details.

Use `AppModel.selectableTopics` for active IDs and labels. `EpisodeRepository.topics(for:)` returns the evidence for a listed episode, including whether it inherited its topic. Only the [reviewed vocabulary](BetterPodcasts/Model/Topics.swift) supplies topic search terms. Cache those terms by taxonomy, catalog and listing revision. See the [topic decision](Docs/adr/0010-reviewed-topics.md).

**Checking for new episodes.** Open a show to see its local list. The app checks the publisher in the foreground if an hour has passed since the last successful check. Pull down to check sooner. Checks share one request per feed with up to three running at once. Launching the app alone starts no feed checks.

After an error the app keeps the list and shows **Try again**. Automatic checks pause for five minutes. If a publisher asks you to wait, the app shows the retry time and honors it even on a pull. **Play latest** starts from the newest cached listing when one is available. Streaming still requires a connection.

The app keeps the newest 100 known entries per refreshed show and older entries you interacted with, including playlist, queue and downloaded episodes. A shortened feed can leave older listings visible. Without a publisher ID, a changed audio URL can produce a separate entry. Your position stays with the original. See the [feed refresh decision](Docs/adr/0008-feed-refresh.md).

## Tests

See the [pull request checks](Docs/CI.md) for the default simulator run, pinned tools and local verification commands. The [download checks](Docs/MediaDownloads.md) cover file recovery, suspended transfers and relaunch.

Use **⌘U** to run the parser, Relate persistence, service isolation and navigation tests.
After SwiftPM resolves packages, default tests use local feeds, artwork and silent audio.
They exercise the player and restore a saved, downloaded episode and playlist after relaunch.
Each UI test gets a fresh `BP_TEST_LIBRARY` UUID.

Run the separate [manual publisher checks](Docs/CI.md#live-publishers) for The History
of Rome and Acquired. They use muted audio and real network services. Verify lock-screen
controls, interruptions and suspended transfers on hardware.

For the [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume) and [D1](DesignSpike/UserStories.md#d1-browse-the-local-catalog) upgrade check, run [LibraryStoreTests](BetterPodcastsTests/LibraryStoreTests.swift) with `-only-testing:BetterPodcastsTests/LibraryStoreTests`. To repeat the check on screen, call `LegacyLibraryFixture.write(to:)` from a hosted test with a new `URL.temporaryDirectory` path named `<UUID>.rl`. Launch the debug app with that UUID in `BP_TEST_LIBRARY`. Check Saved for Second, History for First then Second, and Up Next for Third then Second. Open the mini player and confirm First is paused at 0:23 and 1.25× after relaunch. The test compares the exact 23.125-second value in storage. The fixture’s show stays in Following and the Road playlist, outside Discover.

For work item 1E and [D1](DesignSpike/UserStories.md#d1-browse-the-local-catalog) / [L2](DesignSpike/UserStories.md#l2-prepare-and-play-offline), run the production test command in [AGENTS.md](AGENTS.md#build-and-verify) with `-only-testing:BetterPodcastsTests/EpisodeRepositoryTests -only-testing:BetterPodcastsUITests/CachedBrowseTests`. The store tests interrupt one-row batches, reopen the library and compare revisions, dates, IDs and ordered membership. For an on-screen check, launch with a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=fixtures` and `BP_TEST_FEED=hanging`. Open Discover → Acquired and download Morning ferry while the refresh indicator is visible. Relaunch with the same UUID and check the snapshot date and downloaded indicator. Set `BP_TEST_FEED=offline` and check Try again on Acquired and the empty 99% Invisible screen. Compare the [mock](DesignSpike/Previews/show.png) on phone and tablet. See the [manual filter checks](Docs/CI.md#manual-episode-filters) for shared recommendations and playable results.

For work item 1F and [D1](DesignSpike/UserStories.md#d1-browse-the-local-catalog) / [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume), run the same simulator command with `-only-testing:BetterPodcastsTests/FeedRefreshTests -only-testing:BetterPodcastsUITests/CachedBrowseTests`. With a fresh fixture UUID, open **99% Invisible** to cache Crossing the bay. Relaunch offline with the same UUID and pull down. Confirm the stale warning, retry and playable listing. Relaunch with normal fixtures and tap **Try again**. Open the episode details, play it, then check Library → History for Crossing the bay. Verify the entry and player survive. On hardware repeat while a transfer finishes and a position is saved, then relaunch disconnected and verify playback from local audio in [#18](https://github.com/johnymontana/better-podcasts/issues/18).

For work item 1I, run the same command with `-only-testing:BetterPodcastsTests/DiscoverPagingTests -only-testing:BetterPodcastsUITests/DiscoverJourneyTests`. The store tests reopen a fixture with tied dates, undated items, retired shows and a publisher correction. See the [Discover checks](Docs/CI.md#discover-and-details) for phone and tablet comparisons.

For work item 2F, run the same command with `-only-testing:BetterPodcastsTests/TopicGraphTests -only-testing:BetterPodcastsUITests/TopicFilterTests`. Follow the [topic checks](Docs/CI.md#reviewed-topics) to compare the picker with the catalog and repeat a correction on the same library.

### Library and playlists

For [1J](https://github.com/johnymontana/better-podcasts/issues/37) and [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume), run the [production command](AGENTS.md#build-and-verify) on iPhone and iPad with both selectors, `-only-testing:BetterPodcastsTests/PlaylistEditingTests -only-testing:BetterPodcastsUITests/LibraryJourneyTests`. Require tests in both suites and zero failures. The store tests use a temporary name constraint to force a real write failure, remove it and retry. They compare ordered membership and listening state after checkpoint and reopen.

To repeat the journey with local fixtures, start with a fresh `BP_TEST_LIBRARY` UUID and `BP_TEST_MODE=fixtures`. Queue Crossing the bay from 99% Invisible. Relaunch with that UUID and `BP_TEST_FEED=offline`. Follow Acquired and save Morning ferry. Download its local fixture audio. On its episode menu, use Add to Playlist → New Playlist. In Library → Playlists create another list. Check the empty view, select episodes and cancel. Add both episodes, move the second up in Edit, then cancel and confirm deletion of the first list. Relaunch. Verify the surviving order and download, the original one-item queue, Saved episodes and Following. Compare the [Library reference](DesignSpike/Previews/library.png) on both device families. Try the arrows with larger text, dark appearance, VoiceOver and Reduce Motion. Repeat on disconnected hardware for [#18](https://github.com/johnymontana/better-podcasts/issues/18).

### Time-limited mixes

The [mix selector](BetterPodcasts/Model/MixBuilder.swift) works offline without a model. Any selected topic can match. An optional seed show favors more shared positive recommendations, then a matching phrase ranks by keyword score. Ties use ascending episode ID. The selector considers each ID once. It takes the first fitting item from each show before returning to repeat shows in rank order. It can leave unused time.

For each verified download, subtract the saved resume position from the current file length, then divide by playback speed. A replay counts from zero. Missing audio, unknown lengths and invalid positions stay out. Each addition must fit the remaining seconds before display rounding. If files, speed, progress or queue order change during confirmation, review again. See [ADR-0021](Docs/adr/0021-time-limited-mixes.md).

For [4E](https://github.com/johnymontana/better-podcasts/issues/23) and [L3](DesignSpike/UserStories.md#l3-build-a-time-limited-mix) / [L1](DesignSpike/UserStories.md#l1-save-queue-and-resume), run the [production command](AGENTS.md#build-and-verify) with `-only-testing:BetterPodcastsTests/MixBuilderTests -only-testing:BetterPodcastsUITests/MixJourneyTests`. Check both suites ran with zero failures. Repeat on iPhone and iPad against the [mix reference](DesignSpike/Previews/mix.png).

1. Launch with a fresh `BP_TEST_LIBRARY` UUID, `BP_TEST_MODE=baseline`, `BP_TEST_FEED=offline` and `BP_TEST_FORBID_STREAMING=1`. Queue and download Acquired’s local episodes 1, 2 and 3. Turn on Offline mode.
2. In Library → Build a mix, check the 90-minute preview. Choose Business, then another topic too. Remove episode 1 with its checkmark. Check the unused time increases. Cancel and verify all three remain queued.
3. Reopen and save as Commute. Verify playback stays idle and the queue stays intact. Reopen, cancel the replacement prompt, then confirm it. Relaunch. Check Commute and Up Next both list 3 before 2.
4. Play part of a download, pause and compare the next preview at 1× and 2× in Now Playing. Try large text, dark appearance, VoiceOver and Reduce Motion. Repeat disconnected on hardware for [#18](https://github.com/johnymontana/better-podcasts/issues/18) and compare future ranking changes in [#24](https://github.com/johnymontana/better-podcasts/issues/24).

## Contributing

The [implementation guide](Docs/Delivery.md) maps the six [GitHub milestones](https://github.com/johnymontana/better-podcasts/milestones) to their issues, design targets and release checks.

Start with [AGENTS.md](AGENTS.md) for engineering practices. Read the [architecture decisions](Docs/adr/) on GitHub or [query the Markdown vault](Docs/adr-vault.md) locally with Relate. Run `python3 scripts/check_adrs.py` after changing a decision or the vault schema. The [offline discovery plan](Docs/OfflineDiscovery.md) describes proposed work.
