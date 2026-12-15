# Catalog provenance review · December 14, 2026

The maintainer approved the six withdrawals and corrections for [draft PR #43](https://github.com/johnymontana/better-podcasts/pull/43)
under [ADR-0002](../../../Docs/adr/0002-discussion-catalog.md). This decision covers
the show list and Debug candidate. Release distribution, individual endorsements,
comment excerpts and episode evidence remain unapproved.

The [ledger](provenance.csv) reconciles all 324 IDs in the
[original catalog](https://github.com/johnymontana/better-podcasts/blob/a8e31747c614ba9040ef545e663026440ea2f644/BetterPodcasts/Resources/Catalog.json).
Of those, 310 retain their original source, eight move to stronger evidence
and six have a blank active post. The [318 active shows](../../../BetterPodcasts/Resources/Catalog.json)
point to 182 distinct items in the [same pinned discussion](revision.json).
Opening a show links back to that item, even where its author was critical.
Library records retain their stable IDs. Saved episodes, playlists, positions
and follows can outlive a catalog entry.

## Withdrawals

| Show | HN item | Why the evidence falls short |
|---|---|---|
| Dan Snow’s History Hit | [50883070](https://news.ycombinator.com/item?id=50883070) | A presenter is named. [Another reply](https://news.ycombinator.com/item?id=50882131) identifies a different program on the network. |
| The Gray Area with Sean Illing | [50876977](https://news.ycombinator.com/item?id=50876977) | The alternative spelling matches [other](https://podcasts.apple.com/us/podcast/the-grey-area/id1883689737) [programs](https://podcasts.apple.com/us/podcast/the-grey-area/id1743390250). Neither Vox nor the host is specified. |
| The a16z Show | [50877239](https://news.ycombinator.com/item?id=50877239) | The link goes to a [network](https://a16z.com/podcasts/). The [reply](https://news.ycombinator.com/item?id=50879593) repeats the brand. |
| OMR Podcast | [50882426](https://news.ycombinator.com/item?id=50882426) | The abbreviation fits [several programs](https://omr.com/de/podcast-overview). |
| The Jefferson Fisher Podcast | [50887799](https://news.ycombinator.com/item?id=50887799) | A name variant and topic could refer to the [presenter's other work](https://www.jeffersonfisher.com/about-us). |
| David Senra | [50888069](https://news.ycombinator.com/item?id=50888069) | The [host has two shows](https://www.davidsenra.com/about). The explicit [Founders reference](https://news.ycombinator.com/item?id=50876979) belongs to the other feed. |

## Supported matches

[Huberman Lab](https://news.ycombinator.com/item?id=50880470) has a full-title mention
elsewhere in the archive. The ledger also replaces weaker sources with fuller
titles or host and publisher context for [Dwarkesh Podcast](https://news.ycombinator.com/item?id=50883217),
[The Joe Rogan Experience](https://news.ycombinator.com/item?id=50884544),
[Freakonomics Radio](https://news.ycombinator.com/item?id=50881402),
[The Vergecast and Decoder](https://news.ycombinator.com/item?id=50883202),
[The Daily](https://news.ycombinator.com/item?id=50887799) and
[The Blindboy Podcast](https://news.ycombinator.com/item?id=50889346).

| Previously questioned source | Identity evidence and proposed stance |
|---|---|
| [Popcast](https://news.ycombinator.com/item?id=50881146) | The title and [Billy Corgan interview](https://podcasts.apple.com/in/podcast/id120315823?i=1000797683162) agree. Neutral. |
| [Technically Qualified](https://news.ycombinator.com/item?id=50885102) | A direct [publisher link](https://www.technicallyqualified.fm/) identifies the show. Self-promotion stays neutral. |
| [Inner Cosmos](https://news.ycombinator.com/item?id=50887601) | Explicit reference to the host's show, confirmed by [David Eagleman](https://eagleman.com/podcast/). The listener objects to the advertising. Critical. |
| [Patrick Boyle On Finance](https://news.ycombinator.com/item?id=50888196) | The [publisher](https://www.onfinance.org/) identifies the video and audio editions. The post describes listening habits. Neutral. |

The [review table](review.csv) includes eight additional post/show pairs from
publisher links, aliases and replies. An article about a publication and
personal remarks about a host stay quarantined. Ambiguity, a subscription,
self-promotion or enthusiasm for one episode alone cannot count as a supporter.
All proposed stances remain outside the shipped graph.

## Feed and starter checks

A separate metadata check on December 14 in Denver (December 15 UTC) used
the [capture limits](../../../scripts/starter/capture.py) on the original 324
HTTPS feeds. One timeout succeeded on a compressed retry. Each feed yielded
audio entries through [FeedClient](../../../BetterPodcasts/Services/FeedClient.swift).
The ledger records the SHA-256 of the **recheck**. Of 324 responses, 272 matched
the earlier XML digests. The remaining 52 changed. The original dates and
hashes in the frozen input still identify the original extraction.

All 916 original episode IDs appeared in the second pass. 901 audio URLs
matched directly. Of 324 feeds, 316 advertised HTTPS audio. Three more
worked after upgrading the scheme. Five BBC feeds required the publisher's
HTTPS selector as well as the scheme. For those eight feeds we checked
headers for 24 references over HTTPS. The corrected routes returned HTTP 200
and audio/mpeg, including all 15 BBC references. All five BBC XML digests
matched the originals. We preserved episode IDs, including the preexisting
URL fallback when no GUID is available. These checks did not download audio
or test playback.

Removing six shows dropped 15 listings. Four further exclusions in the
[generator](../../../scripts/starter-catalog) apply to exact dated input
hashes and episode IDs. [Hunting Warhead](https://news.ycombinator.com/item?id=50888779)
is [season one of a shared feed](https://podcasts.apple.com/us/podcast/hunting-the-suicide-salesman/id1480270157).
All three starter items belong to season two. A 15-second Redbar clip appeared
on 28 different items. The [result](../../../StarterCatalog/StarterManifest.json)
contains 897 unique listings across 300 shows and accounts for 18 remaining
shows without listings. 298 URLs contain publisher routing parameters. Keep
the candidate out of Release pending a rights decision for these exact bytes.

| Artifact | SHA-256 |
|---|---|
| [Review ledger](provenance.csv) | `2c915de19534c460fd132fe8b3691566ce7d1d189d4dbfa869aa3c739e6cc296` |
| [Active catalog](../../../BetterPodcasts/Resources/Catalog.json) | `91c046eddd117ab9ca487cece2fe34299e96ca11cfd7991b27ffc59f0dad10ed` |
| [Starter seed](../../../StarterCatalog/StarterCatalog.json) | `dee49b85c6cd79cdefbe7dee790ab35c8c8bb8e6b093167a263436c3380efff1` |
| [Discussion seed](seed.json) | `11b903e1125088da1dbcd0cfe79f8c233aa78c5da784986990e5596fbf9bd0e5` |
