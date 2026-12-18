# A listening tour of Related Podcasts

[Project home](../../README.md) · [Player guide](../PlayerGuide.md) · [All nine journeys](../Journeys.md)

Follow a recommendation from a pair of covers to the original discussion, then plan a listen for the road. These are [simulator captures](#about-these-screenshots) with staged libraries. Select any screen to see it at full size.

## Follow a recommendation

In **Discover**, two contributors connect **Acquired** and **Dan Carlin’s Hardcore History**. Tap a cover to open a show. On a wide iPad you can browse the episodes, check for downloads and return to the other cover without leaving the list.

[![On iPad the Acquired show opens beside Discover, showing Following, its Hacker News source and downloaded episodes](Show-iPad.png)](Show-iPad.png)

Choose **See who recommended both → Contributor 7**. The [discussion view](Discussion-iPad.png) connects that recommendation to the parent comment, a reply and the episode *How Visa built its payment network*. The [reviewed snapshot](../../Data/Discussion/2026-12-15/Review.md) keeps the links and withholds usernames and comment text.

## Build a mix

<p align="center">
  <a href="Home.png"><img src="Home.png" width="31%" alt="Home with a paused Acquired episode, six downloads and three episodes in Up Next"></a>
  <a href="Library.png"><img src="Library.png" width="31%" alt="Library in dark mode with Build a mix, Offline, saved episodes and the Coast road playlist"></a>
  <a href="Mix.png"><img src="Mix.png" width="31%" alt="Two Search Engine episodes total 1 hour, 12 minutes and 32 seconds at 1.25 times speed, leaving 17 minutes and 28 seconds"></a>
</p>

**Home → Library → Build a mix.** At 1.25×, two unfinished Search Engine episodes fit a 90-minute ride with **17:28 to spare**. Exclude one and see how the preview changes. **Save as playlist** leaves the current queue intact. [How the time budget works](../PlayerGuide.md#time-limited-mixes)

## Take the queue offline

[![Home and Offline side by side on iPad, showing six downloads in the library, all three queued episodes ready, and the controls to play or shuffle](Offline-iPad.png)](Offline-iPad.png)

**Six downloaded, three queued.** The count on Home covers the whole library. The **3 of 3 ready** message on the right covers just Up Next. Check your selection before turning on Offline mode. [Prepare a trip](../PlayerGuide.md#downloads-and-trips)

## Listen on iPhone

<p align="center">
  <a href="Discover.png"><img src="Discover.png" width="31%" alt="Two connected shows in Discover and the button to see their shared recommendations"></a>
  <a href="NowPlaying.png"><img src="NowPlaying.png" width="31%" alt="The Acquired episode playing at 1.25 times speed with a waveform and one-tap access to Transcript and Up Next"></a>
  <a href="Offline.png"><img src="Offline.png" width="31%" alt="Archie next to Available offline for the confirmed queue"></a>
</p>

Switch between destinations with the tabs. Tap the mini player to open the waveform and playback controls. [Now Playing and Up Next](../PlayerGuide.md#now-playing-and-up-next)

## About these screenshots

Captured on December 17, 2026 with the **RelatedPodcasts** Debug scheme from [PR #75](https://github.com/johnymontana/better-podcasts/pull/75) at [`bd91f65`](https://github.com/johnymontana/better-podcasts/commit/bd91f6593acfd1c0acc71844888e3b56509bc1fd). The captures use iOS 26.5 Simulator at default text size. Home, Discover, the mix and Offline use Light on iPhone 17 Pro. Library, Now Playing and the iPad Pro 13-inch (M5) screens use Dark.

- A temporary test setup populated isolated libraries with [reviewed listings](../../StarterCatalog/README.md), the [approved discussion](../../Data/Discussion/2026-12-15/Review.md) and locally cached [cover art](../../DesignSpike/Covers/). The app’s views rendered each screen with Offline mode on.
- Follows, saved items, progress, playlists, trip pins and the queue were staged. Silent test files matched listing durations to exercise playback and mix timing. The displayed file sizes reflect those fixtures. A fresh install has no recordings, history or preloaded artwork.
- For repeatable regression checks use the [production comparison](../Journeys.md#repeat-a-comparison) with its smaller fixtures. For simulated design walkthroughs use [Postcard](../../DesignSpike/README.md). Physical testing and release decisions are tracked [separately](../Delivery.md#evidence-and-sign-off).
