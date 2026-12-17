# Catalog provenance review · December 14, 2026

The maintainer approved the six withdrawals and corrections for [draft PR #43](https://github.com/johnymontana/better-podcasts/pull/43)
under [ADR-0002](../../../Docs/adr/0002-discussion-catalog.md). The initial
decision covered the show list and Debug builds.

## Catalog approval · December 15, 2026

The repository maintainer approved the catalog in response to the outstanding
review for [#4](https://github.com/johnymontana/better-podcasts/issues/4) and
[#8](https://github.com/johnymontana/better-podcasts/issues/8). This records
the scope of that approval for the December 14 capture.

- **Starter listings.** Distribute the 318-show catalog and the 897 listings,
  including the reviewed public HTTPS routes, dates, durations and generated
  labels. Keep the four editorial exclusions and the 18 coverage gaps.
  Retain empty summaries and artwork placeholders. Exclude publisher episode
  titles, artwork files, transcripts, audio and raw feeds.
- **Discussion.** Use the 546 classifications in the reviewed table. Retain
  the 60 quarantined spans, including 14 unverified episode references, outside
  the app. Withhold the four draft summaries, original text, usernames and
  all episode links. The app receives only the compact seed with 455 positions,
  357 revision-local author numbers and 518 distinct post/show links. Only
  the 261 positive links can contribute to shared recommendations.
- **Scope.** This decision covers catalog distribution in the Release build.
  New content needs fresh review. Device verification, architecture decisions
  and approval to ship the app remain separate.

The [reviewed revision](https://github.com/johnymontana/better-podcasts/tree/d1328a7635ced4a2145015d0c7cac7ccdee422dd)
had starter manifest SHA-256 `4b06fc5492dd902d64afc876116d83642e5a0170b8c96e5696d0e99757617daf`
and discussion manifest SHA-256 `2e40f4da3fab3d985f92ba06fc9b63eca4759a67ddb6efd88b864f95b0ef8ac8`.
Promotion changes only the starter distribution label, marks the reviewed
spans approved, clears draft context and regenerates the discussion files.
The show catalog, starter listings, positions and exceptions are unchanged.
The [archived Release checksums](CatalogRelease.sha256) bind the resulting
manifests and app resources to this decision.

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

| Previously questioned source | Identity evidence and approved stance |
|---|---|
| [Popcast](https://news.ycombinator.com/item?id=50881146) | The title and [Billy Corgan interview](https://podcasts.apple.com/in/podcast/id120315823?i=1000797683162) agree. Neutral. |
| [Technically Qualified](https://news.ycombinator.com/item?id=50885102) | A direct [publisher link](https://www.technicallyqualified.fm/) identifies the show. Self-promotion stays neutral. |
| [Inner Cosmos](https://news.ycombinator.com/item?id=50887601) | Explicit reference to the host's show, confirmed by [David Eagleman](https://eagleman.com/podcast/). The listener objects to the advertising. Critical. |
| [Patrick Boyle On Finance](https://news.ycombinator.com/item?id=50888196) | The [publisher](https://www.onfinance.org/) identifies the video and audio editions. The post describes listening habits. Neutral. |

The [review table](review.csv) includes eight additional post/show pairs from
publisher links, aliases and replies. An article about a publication and
personal remarks about a host stay quarantined. Ambiguity, a subscription,
self-promotion or enthusiasm for one episode alone cannot count as a supporter.
Multiple spans for one post and show produce a single link. A mixed opinion stays unclear.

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
shows without listings. 298 URLs contain publisher routing parameters.
Retain the reviewed routes unchanged. A listed episode still requires a
verified download before it is available for offline playback.

| Artifact | SHA-256 |
|---|---|
| [Review ledger](provenance.csv) | `2c915de19534c460fd132fe8b3691566ce7d1d189d4dbfa869aa3c739e6cc296` |
| [Active catalog](../../../BetterPodcasts/Resources/Catalog.json) | `91c046eddd117ab9ca487cece2fe34299e96ca11cfd7991b27ffc59f0dad10ed` |
| [Starter seed](../../../StarterCatalog/StarterCatalog.json) | `dee49b85c6cd79cdefbe7dee790ab35c8c8bb8e6b093167a263436c3380efff1` |
| [Discussion seed](seed.json) | `cd277dba80aece91acb430ad8c8bbbc321475ad941b47138286785743931d86c` |
