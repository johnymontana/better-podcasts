# Related Podcasts documentation

[Project home](../README.md) · [Screenshot tour](Showcase/README.md) · [Run in Xcode](../README.md#run) · [Contributing](../CONTRIBUTING.md)

## Use the player

| I want to… | Where to start |
| --- | --- |
| Find a recommendation and see who made it | [Discover](PlayerGuide.md#discover) → [Offline discussion](PlayerGuide.md#offline-discussion) → [Episodes mentioned on HN](PlayerGuide.md#episodes-mentioned-on-hn) |
| Pick up an episode or change the queue | [Home](PlayerGuide.md#home) → [Now Playing and Up Next](PlayerGuide.md#now-playing-and-up-next) |
| Fit a playlist into a train ride | [Library, playlists and mixes](PlayerGuide.md#library-playlists-and-mixes) → [Downloads and trips](PlayerGuide.md#downloads-and-trips) |
| Find a phrase or guest | [Search and similar episodes](PlayerGuide.md#search-and-similar-episodes) · [Read and seek](PlayerGuide.md#read-and-seek) · [Guest coverage](PlayerGuide.md#guest-coverage) |
| Understand what stays on the device | [Data and storage](PlayerGuide.md#data-and-storage) · [Cached episodes](PlayerGuide.md#cached-episodes) · [Optional answers](PlayerGuide.md#on-device-answers) |

## Work on the app

- **Design.** Compare [the approved visual direction](../docs/design/related-podcasts/design.md), [Postcard](../DesignSpike/README.md) and its [walkthroughs](../DesignSpike/Walkthrough.md) with the [production journeys](Journeys.md). The [nine stories](../DesignSpike/UserStories.md) connect each route to its issue history.
- **Code.** Follow a tap through the [architecture](../README.md#architecture) and [Relate graph](../README.md#relate). Read the [current decisions](adr-vault.md#current-decisions) before changing a contract. Check [delivery and follow-ups](Delivery.md) for existing work.
- **Data.** Start with [catalog eligibility](adr/0002-discussion-catalog.md), the [discussion review](../Data/Discussion/README.md), the [starter pipeline](../StarterCatalog/README.md) and the [approved files](../Data/CatalogRelease.sha256). The [standalone HN study](../HNPodcastGraph/README.md) uses a separate graph. The [original discovery proposal](OfflineDiscovery.md) preserves the early experiments.

## Verify a change

Run [pull request checks](CI.md#run-locally) against isolated libraries. Use the [release reviews](Delivery.md#evidence-and-sign-off) for decisions that require a signed device.

| Area | Test procedures and evidence |
| --- | --- |
| Startup and upgrades | [Baselines](Baselines.md) · [Interrupted launch and resume](FlightTest.md#launch-and-resume-checks-for-18) |
| Playback and offline use | [Local audio, transfers and controls](MediaDownloads.md) · [Flight test](FlightTest.md) · [Physical run sheet](FlightTest.md#physical-run-sheet) |
| Discovery and search | [Graph and timing checks](DiscoveryChecks.md) · [Search benchmark](SearchBenchmark.md) · [Notes preparation](NotePreparation.md) |
| Optional capabilities | [Ranking](RankingEvaluation.md) · [Transcripts, speech and guests](TranscriptEvaluation.md) · [Local answers](AnswerEvaluation.md) |
