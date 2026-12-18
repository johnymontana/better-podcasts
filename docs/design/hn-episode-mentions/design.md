# Episodes mentioned on Hacker News

Design approved December 15, 2026 · D1, D2, L1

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

A listener can start with the discussion even if they cannot remember the show. Keep the show shelf’s **See all** destination and the existing episode filters intact. A thread-only feature would require finding the right show or post first.

Opening Hacker News itself remains an explicit action subject to [Offline mode](../../../Docs/adr/0011-offline-mode.md).

### Review the whole thread

Check the 14 leads first, then inspect every other position in the same capture, including direct links, names, episode numbers, guest or topic descriptions and replies that need a parent to identify the show. The Popcast example illustrates what a pass limited to the flags would miss. Keep raw captures private. Record coverage and the reason for each exclusion so review can distinguish a missed item from an unresolved one.

### Keep possible matches separate

Use **Confirmed mentions** for an unambiguous reference to one publisher episode. Give uncertain associations their own **Possible episodes** section. Hiding every ambiguous lead would lose useful clues. Mixing them into the confirmed list would misrepresent what the author said.

Treat the existence of an episode and the author’s intent as separate questions. A possible association cannot create `VERIFIED_FOR`, `REFERS_TO`, a **This episode** claim, a show endorsement or a citation that assumes a confirmed match. A feed refresh alone cannot promote it. Keep unreviewed leads out of the app.

### Make eligible listings usable immediately

Include every eligible match even when it falls outside the latest three episodes. Reuse an existing listing by stable ID. Waiting for refresh would leave a fresh offline installation unable to queue a match and might miss an old episode altogether. Preserve current approved matches across a short feed or a refresh that would trim an untouched listing. When review withdraws a match, remove its source and special retention while preserving listener state and any other valid reason to retain the episode.

Every bundled listing needs a confirmed catalog show, a stable show-scoped episode ID and an approved public HTTPS audio route. Reuse the [starter checks](../../../scripts/starter-catalog) for safe URLs, editorial exclusions and generated metadata. Bundle no recordings. Require a verified file for offline playback. Loading or queuing a listing must never start a download.

## Episode labels and actions

| Listener question | Decision | Reason |
| --- | --- | --- |
| How specific must a possible match be? | Include each plausible publisher episode a reviewer can justify. Give a short explanation such as “The guest appeared twice and the post gives no date.” | A whole series does not establish that the author meant each installment. Selecting a single winner would hide real ambiguity. |
| Can I queue a possible episode? | Give both groups the same starter listings and actions when eligible. Carry **Possible match** through to the source card. | The episode itself can be real and playable even when its connection to the post is uncertain. |
| What will I see before refresh? | Use short, independently written and reviewed topic labels, with the show and date when known. Prefer a publisher title once fetched. | A date alone rarely identifies the topic. The current approval excludes redistributing publisher titles. |
| What if there is no distributable audio URL? | Show the approved label and post as **Listing unavailable**. Omit play, download, save and queue controls for this reference. | Listeners can trace the mention without a fabricated episode or a dead playback control. |

## Listener journey

Follow [D1](../../../DesignSpike/UserStories.md#d1-browse-the-local-catalog), [D2](../../../DesignSpike/UserStories.md#d2-trace-recommendations-to-hn) and [L1](../../../DesignSpike/UserStories.md#l1-save-queue-and-resume) in the [Postcard project](../../../DesignSpike/RelatedPodcastsDesign.xcodeproj).

1. **[Discover](../../../DesignSpike/Previews/home.png)** shows a single navigation row under the show shelf. Its accessible name is **Episodes mentioned on HN**. Opening it leaves **New episodes** and its filters unchanged.
2. **Episodes mentioned on HN** shows confirmed mentions first. Place possible episodes under their own heading, with the reason for uncertainty visible in each row. A listener can tell what is uncertain without opening the post. Show the podcast, episode label, date when known and audio status. For an eligible listing, distinguish **Listing only** from **Downloaded** using a verified file check. A **Listing unavailable** row opens its source, with no media or library controls.
3. **[Episode details](../../../DesignSpike/Previews/episode.png)** offers the existing save and queue actions. The **From Hacker News** card distinguishes **This episode**, **Possible match** and **Show only**. Keep the last as the fallback for an episode with no reviewed association. Include all supporting posts, with separate labels per source. One source goes straight to its item. For several, offer a list by item with the date when known.
4. **[Hacker News](../../../DesignSpike/Previews/thread.png)** opens at the exact item, including a nested reply. Show only that item’s own links, preserving the distinction between confirmed and possible. Keep the offline position, parent, replies and explicit website link. Use the existing contributor numbers and text-unavailable message. The mock’s sample identities and paraphrases stay in the design project.

Group listings by show and episode ID. Multiple spans in one post produce one source per episode. Multiple posts produce one row with every distinct source reachable. If one source is confirmed and another possible, put the episode in the confirmed section once and retain the second source’s uncertainty label. Order each section by the first qualifying source in thread order, then span start and episode ID for stability. This avoids implying a popularity ranking.

Hide an empty section. If neither has entries after a successful review import, show **No reviewed episode mentions yet** with a route back to the shows. Distinguish preparation and import failure from an empty result. Offer a local retry after failure and retain the last usable revision when valid.

## Review and publication

**During catalog preparation**, use the same capture for the show and episode reviews. Keep episode decisions in a separate ledger keyed by revision, item ID, span and candidate. A single span may have several plausible candidates. Record any parent used, the active show ID, match method, publisher evidence, episode identity where available, certainty, reason and approval status. A reviewer must check both identity and distribution. Only an approved association can be shown as possible. A pending decision, an unsupported guess or a quarantined record stays outside the bundle.

Use the production feed parser to resolve listing identities. Freeze only the approved facts needed to rebuild the listings. For every released reference, validate the post, supporting parent when required, matching catalog show, publisher evidence and the corresponding listing or explicit exclusion. Reject mismatched shows, conflicting decisions for the same source and target, unsafe URLs and stale hashes. Keep raw text, usernames and private captures out of the app. No live HN crawl, on-device matching or model is required.

Store approved possible associations separately from verified links. Include only the reviewed reason and identifiers needed for display and navigation. For an identified episode without a distributable listing, use a reviewed publisher reference to group its sources within the revision. Never synthesize an episode ID from a title, expose a withheld URL or insert a placeholder into the library. Keep unsupported guesses out of both sections.

**In the bundle**, retain the ordinary starter selection and add the eligible episode IDs it missed. De-duplicate the union by stable ID. An extra listing never displaces a recent one. Version the generator and include the review and listing input digests in the revision. A change to certainty alone must produce a new revision. Record counts separately for source spans, released associations, unique episodes and additional listings. Obtain fresh maintainer approval for the exact resources and manifests before updating the release pins.

**In the app**, stage on the shared [library database](../../../BetterPodcasts/Model/LibraryStore.swift) in bounded, resumable batches. Associate the discussion revision with its expected catalog and starter digests. Publish the complete matching set atomically, so a failure between [starter import](../../../BetterPodcasts/Model/EpisodeRepository.swift) and discussion publication cannot expose mismatched evidence. Read each page and revision in one snapshot. Invalidate obsolete reads, open source cards and thread rows when evidence changes. Purge retired records and derived data in batches.

Keep ordinary listings and listener activity independent of the discussion. The [current feed merge](../../../BetterPodcasts/Model/FeedRefresh.swift) trims untouched episodes by date. Retain eligible listings for the active review in addition to that window, including on upgrade when the show already has a feed revision. This is metadata retention only. It cannot mark an episode as played, saved or pinned for download. Prefer publisher corrections for the same ID. Never duplicate the episode or overwrite [listener state](../../../Docs/adr/0004-library-migration.md).

Before implementation, record the durable changes to [starter selection](../../../Docs/adr/0005-starter-catalog.md), retention and discussion evidence in the [decision vault](../../../Docs/adr-vault.md). Preserve prior reasoning and link successors where an accepted contract changes. Design approval covers the behavior. Distribution approval and release verification remain separate.

## How to verify the design

| Case | Observable result |
| --- | --- |
| Full review | The coverage report accounts for the root, all nested positions and each original flagged span. It marks changed or missing evidence explicitly. Every released claim traces to an approved source and publisher record. |
| First launch in Offline mode | Use an isolated library with synthetic data. Open an older match, save it, queue it and reopen the library. Verify order and saved state. The episode stays out of History, shows no download checkmark and triggers no external request. |
| Source accuracy | Include duplicate spans, two posts for one episode, one post naming several episodes and a reply needing a parent. Follow each link both ways. A possible association never counts as confirmed. Show endorsement counts remain unchanged for an unchanged show review. |
| Uncertainty and availability | Queue a possible match and verify its explanation persists on the source card. Check the reviewed label before refresh and the publisher title afterward. Open a source-only row and verify it exposes no media or library actions. |
| Identity and retention | Use two shows with a matching title. Refresh with more than 100 newer entries, a shorter archive and a corrected enclosure for a known GUID. Keep the correct listing exactly once. A changed URL without a GUID cannot inherit a match automatically. |
| Upgrade and withdrawal | Interrupt staging on an existing store. Reopen, finish and repeat. Withdraw a post or its parent evidence while details are open. Recheck after a feed refresh. Retired links disappear everywhere, including cached screens. Keep follows, saved items, progress, queue order, playlists and audio pins. |
| Accessibility | Compare iPhone and iPad with the [Postcard guide](../../../DesignSpike/README.md#postcard-design-system). Verify large text, dark appearance, VoiceOver and Reduce Motion. Announce uncertainty and file availability in words. Use the standard stacked episode controls at large sizes. |

Use the production scheme for persistence and offline checks. Extend the [snapshot checks](../../../scripts/discussion/test_snapshot.py), [discussion repository tests](../../../BetterPodcastsTests/DiscussionRepositoryTests.swift) and [discovery journey](../../../Docs/DiscoveryChecks.md). Keep the current approved snapshot as a regression case. Rebuild reviewed outputs twice offline and compare exact bytes. Update the player guide, diagrams and production screenshots when the route ships.

## Research for implementation

Check whether the pinned source bytes remain available. Measure distinct confirmed, possible and unresolved references against public publisher feeds. Report overlap with existing listings and test the size of the combined seed against the 512 KiB budget. Keep the original capture and its approval intact. The design does not approve any real episode for release.
