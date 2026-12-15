# Episodes mentioned on Hacker News

## Destination

Listeners can identify the specific episodes mentioned in [Ask HN: Best podcasts of 2026?](https://news.ycombinator.com/item?id=50876124) and trace each match to the post or reply that named it.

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

## Scope under discussion

The requested scope is episode identification within this one discussion. The app can reuse the existing catalog, thread reader and episode identity. Expanding to other discussions, adding shows or changing playback policy falls outside this request.

## Open questions

- Where should a listener first find these episodes, and should Search gain a filter?
- Should the review cover the entire thread or begin and end with the flagged spans?
- Which descriptions qualify alongside explicit links, and how should ambiguity be handled?
- What should a listener see before the matching listing exists locally?

## Research for planning

Check whether the pinned source bytes remain available. Measure how many distinct references can be verified against public publisher feeds, how many have a starter listing and how many survive ordinary refresh. Report unresolved and inaccessible entries separately. No real episode has been approved through this design.
