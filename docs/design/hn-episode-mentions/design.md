# Episodes mentioned on Hacker News

## Destination

In Discover, listeners can open and queue episodes mentioned in [Ask HN](https://news.ycombinator.com/item?id=50876124), trace them to their posts and explore possible matches separately.

## Scope

- **Discover → Episodes mentioned on HN** opens the collection. Listeners can move between an episode and the original post or reply in the offline thread.
- Review the complete discussion, including the original post and nested replies. Start with the 14 flagged spans. Record both confirmed mentions and separately reviewed possible matches.
- Include a reviewed starter listing for every eligible match. A fresh offline installation supports **Save Episode**, **Play Next** and **Play Last** before the first publisher refresh.
- Keep the app’s current catalog boundary. Other discussions, adding shows, a new Search filter, recommendation ranking, automatic downloads and changes to playback are out of scope.

## What exists

The [December review](../../../Data/Discussion/2026-12-14/Review.md) approved 518 show links across 455 thread positions. It held back all episode links, comment text and usernames. The [review table](../../../Data/Discussion/2026-12-14/review.csv) flags **14 spans across 10 posts** for independent episode verification. That count measures leads. Several spans can point to the same episode or to a whole series.

| Lead | What the reviewer still needs to establish |
| --- | --- |
| [Item 50877348](https://news.ycombinator.com/item?id=50877348) mentions Visa and a series about the Mongols. | Find the exact Acquired feed entry for Visa. A series name alone leaves the individual installments unspecified. |
| [Item 50881146](https://news.ycombinator.com/item?id=50881146) helped identify Popcast through a Billy Corgan interview. | Check the source against the publisher’s episode record. The show review alone establishes no episode link. This item falls outside the 14 flagged spans. |
| [Item 50882726](https://news.ycombinator.com/item?id=50882726) contains four flagged spans. | Assess each independently. One reply can identify several episodes. |

The [snapshot builder](../../../scripts/discussion/build.py) accepts `episode` spans only in quarantine and emits no episode references. The [app importer](../../../BetterPodcasts/Model/DiscussionRepository.swift) already accepts optional `references` with a post ID, catalog show ID, episode ID, verification flag and publisher URL. The [fixture tests](../../../BetterPodcastsTests/DiscussionRepositoryTests.swift) cover resolution and withdrawal.

[Discussion views](../../../BetterPodcasts/Views/Discussion.swift) can show a matching local episode in its thread. Episode details link to the first matching item by ID with **This episode**. Otherwise they link to the show’s source with **Show only**. [Discover](../../../BetterPodcasts/Views/BrowseView.swift) currently separates featured shows from **New episodes**. Neither collection indicates which episodes the discussion names.

## Existing boundaries

- Keep the [reviewed show catalog](../../../Docs/adr/0002-discussion-catalog.md) and [D2 distinction between mentions and endorsements](../../../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn). A post about one episode contributes no extra vote for the show.
- Follow [ADR-0009](../../../Docs/adr/0009-discussion.md). `VERIFIED_FOR` records publisher evidence for the show and episode ID on a present post. `REFERS_TO` connects that post to the exact readable episode. [FeedClient](../../../BetterPodcasts/Services/FeedClient.swift) derives the ID from the show and publisher GUID or, in its absence, the audio URL. Similar titles cannot establish identity.
- [Starter listings](../../../StarterCatalog/README.md) use generated labels and cover up to three episodes per show. [Feed refresh](../../../Docs/adr/0008-feed-refresh.md) retains the newest 100 known episodes plus protected entries. An older reference may never acquire a local listing. A listing gives no assurance of downloaded audio.
- The [snapshot procedure](../../../Data/Discussion/README.md#new-revision-and-approval) requires the original private archive for an exact rebuild. If unavailable, capture and review a separate revision. The checked-in offsets cannot recover the original text. New content needs fresh review before changing [Release checksums](../../../Data/CatalogRelease.sha256).

## Decisions

### Put the collection in Discover

A listener can start with the discussion even if they cannot remember the show. Offer **Episodes mentioned on HN** between the **From Hacker News** shelf and **New episodes**. Keep the shelf’s **See all** destination and the existing episode filters intact. A thread-only feature would require finding the right show or post first.

Open the standard episode detail from a listing. Include a route to each source item in the local reader. From the reader, return to the corresponding episode. Preserve parent and reply navigation. Opening Hacker News itself remains an explicit action subject to [Offline mode](../../../Docs/adr/0011-offline-mode.md).

### Review the whole thread

Check the 14 leads first, then inspect every other position in the same capture, including direct links, names, episode numbers, guest or topic descriptions and replies that need a parent to identify the show. The Popcast example illustrates what a pass limited to the flags would miss. Keep raw captures private. Record coverage and the reason for each exclusion so review can distinguish a missed item from an unresolved one.

### Keep possible matches separate

Use **Confirmed mentions** for an unambiguous reference to one publisher episode. Give uncertain associations their own **Possible episodes** section. Hiding every ambiguous lead would lose useful clues. Mixing them into the confirmed list would misrepresent what the author said.

Treat the existence of an episode and the author’s intent as separate questions. A possible association cannot create `VERIFIED_FOR`, `REFERS_TO`, a **This episode** claim, a show endorsement or a citation that assumes a confirmed match. A feed refresh alone cannot promote it. Keep unreviewed leads out of the app.

### Make eligible listings usable immediately

Include every eligible match even when it falls outside the latest three episodes. Reuse an existing listing by stable ID. Waiting for refresh would leave a fresh offline installation unable to queue a match and might miss an old episode altogether. Preserve current approved matches across a short feed or a refresh that would trim an untouched listing. When review withdraws a match, remove its source and special retention while preserving listener state and any other valid reason to retain the episode.

Every bundled listing needs a confirmed catalog show, a distinct publisher episode ID and an approved public HTTPS audio route. Reuse the [starter checks](../../../scripts/starter-catalog) for safe URLs, editorial exclusions and generated metadata. Bundle no recordings. Require a verified file for offline playback. Loading or queuing a listing must never start a download.

## Open questions

- Which ambiguous leads deserve a slot in **Possible episodes**, particularly series or repeated interviews?
- Should each approved possible match have the same starter listing and actions as a confirmed one?
- How should listeners recognize episodes on first launch before the feed supplies a publisher title?
- How should the collection handle an identifiable episode that lacks a distributable public audio route?

## Research for planning

Check whether the pinned source bytes remain available. Measure distinct confirmed, possible and unresolved references against public publisher feeds. Report overlap with existing listings and test the size of the combined seed against the 512 KiB budget. Keep the original capture and its approval intact. No real episode has been approved through this design.
