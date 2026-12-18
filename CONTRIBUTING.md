# Contributing to Related Podcasts

Start with the [player guide](Docs/PlayerGuide.md) and the [nine listener stories](DesignSpike/UserStories.md). A useful bug report can be as small as a reproducible difference between one of those journeys and the app.

## Report a problem

Check [open issues](https://github.com/johnymontana/better-podcasts/issues) and [recent changes](Docs/Delivery.md) first. Include the device, OS, build or commit, starting screen, steps, expected result and what happened. For offline issues, distinguish **Offline mode**, the **On this device** filter and Airplane Mode. Mention whether the episode was a listing, a stream or a verified download.

Use a disposable library for screenshots and logs. Remove account details, personal listening history, prompts, transcripts and signed media URLs. Keep raw publisher feeds, discussion captures and local databases out of the repository.

## Choose the right project

| I’m changing… | Open in Xcode 26 or later | Check |
| --- | --- | --- |
| The player, local data or media | [RelatedPodcasts](RelatedPodcasts.xcodeproj) | [Production tests](Docs/CI.md#isolated-player-tests) |
| A proposed interaction | [RelatedPodcastsDesign](DesignSpike/RelatedPodcastsDesign.xcodeproj) | [Postcard walkthroughs](DesignSpike/Walkthrough.md) |
| Shared visuals or navigation | Both projects | [iPhone and iPad comparison](Docs/Journeys.md) |

Use the shared scheme matching the project name. **⌘R** runs the app and **⌘U** runs its tests. The production target still uses the `BetterPodcasts/` source directory. For target membership or build settings, update the corresponding `project.yml` and [regenerate with XcodeGen](AGENTS.md#build-and-verify).

## Prepare a pull request

1. Identify the issue and story IDs. Read the [engineering guide](AGENTS.md) and [current decisions](Docs/adr-vault.md#current-decisions). Propose a new decision before changing a durable contract. Routine fixes can start with a regression test.
2. Run the [relevant checks](Docs/README.md#verify-a-change). The default tests use isolated fixtures. Keep [live publisher tests](Docs/CI.md#live-publishers) opt-in. Catalog changes also require [source review](Data/Discussion/README.md) and [offline verification](StarterCatalog/README.md#offline-verification).
3. Explain the listener impact and how to reproduce it. Include test commands, results, skips and outstanding device checks. For UI changes, show both device families, identify test data and report larger text, dark appearance, VoiceOver and Reduce Motion checks.
4. Update the affected guides, links and screenshots. Run `python3 scripts/check_adrs.py` for the [decision graph](Docs/adr-vault.md). Keep [hardware sign-off](Docs/Delivery.md#evidence-and-sign-off) separate from simulator results.
