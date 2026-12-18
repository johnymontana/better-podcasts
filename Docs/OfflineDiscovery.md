# Better Podcasts · Offline discovery and listening

**Historical proposal · December 14, 2026 · iOS 17+ · Relate Swift 1.6.0**

> This plan predates implementation and catalog review. For current behavior see
> the [player guide](PlayerGuide.md), [current graph](../README.md#relate), [accepted decisions](adr-vault.md) and
> [release checks](Delivery.md#evidence-and-sign-off). The [current snapshot](../Data/Discussion/2026-12-15/Review.md)
> includes 318 shows and 977 listings, up from [897 listings](../Data/Discussion/2026-12-14/Review.md).
> The 324 shows and 972 listings below refer
> to the original catalog and proposed workload. The app uses deterministic search.
> [Semantic ranking](RankingEvaluation.md) and [speech](TranscriptEvaluation.md)
> remain evaluations. [Local answers](AnswerEvaluation.md) start off and show
> verified excerpts.

The first release should pass a flight test. Prepare a playlist on Wi-Fi, close the app, enable Airplane Mode, then reopen it. Search for an idea, see why a listener recommended a show, inspect what is actually on the phone, and play a queue without a single network request. This should work even if Apple Intelligence is disabled. Ship voice transcription and generated answers separately.

[The simulator experiment](DiscoveryLab/DiscoveryProbe.swift) uses a disposable database. Its results establish feasibility for specific queries. Production relevance, performance and battery life require separate measurements.

## What listeners could do

| Request | On-device work | Fallback if models or media are missing |
|---|---|---|
| “What else did people who liked Acquired recommend?” | Traverse reviewed recommendations and count distinct authors. Show linked comments, including the original context of a reply. | Always available with the discussion snapshot. Separate explicit endorsements from mere mentions. |
| “Which episodes about how money moves can I play on the plane?” | Search descriptions, HN evidence and indexed transcript passages by meaning and keywords. Apply download and completion filters before ranking. | Exact title, keyword and topic search. Show cached-only episodes in a separate, optional list. |
| “Make a 90-minute queue with a mix of business and history.” | Filter verified files, subtract listened time, apply playback speed, diversify shows and fit a time budget in Swift. Preview before saving. | Topic chips, duration controls and deterministic selection. Never add audio that is unavailable locally. |
| “Where do they talk about Visa’s network effects?” | Search a local transcript and jump to a timed passage. An optional model can summarize matching evidence. | Show the relevant episode, notes and [HN reference](https://news.ycombinator.com/item?id=50877348). Offer a time jump only when supported by timing data. |
| “Who has appeared on two shows I follow?” | Traverse confirmed guest credits across distinct shows. Display the episode evidence and guest role. | Report the coverage of known credits. Skip guesses from a name in descriptive text. |
| “Why did Hacker News like this show?” | Retrieve supporting and dissenting posts. A local model can produce a short, source-linked synthesis. | Display the posts and their reply context directly. |

### Three offline states

1. **Fresh installation, no network.** Ship the curated 324-show catalog, discussion relationships and compact source context, topic names, and a dated starter episode index. Aim for three episodes per show, at most 972. Include small thumbnails where distribution is appropriate and otherwise use the existing placeholders. Ship no episode audio by default. Before distributing third-party content, review what can be packaged. Where necessary, ship IDs and independently written metadata, then let the device cache source text and artwork on first refresh.
2. **After syncing.** Retain bounded metadata, topic and guest links, downloaded transcripts, thumbnails and search indexes. Let users browse cached information immediately. An episode listing is never proof that audio is local.
3. **Prepared for a trip.** Pin selected shows, playlists or the queue. Show verified episode count, playable hours at the selected speed, bytes, last refresh, missing audio and optional language assets. Report partial completion explicitly. A missing transcription model must never block playback. Refresh new episodes and download missing files only when permitted.

## What we measured

- The audited [Ask HN thread](https://news.ycombinator.com/item?id=50876124) snapshot contained one original post, 454 comments and 357 distinct authors including the poster. The raw snapshot was 231,230 bytes, 62,739 bytes gzipped. The [original catalog](https://github.com/johnymontana/better-podcasts/blob/a8e31747c614ba9040ef545e663026440ea2f644/BetterPodcasts/Resources/Catalog.json) had 324 shows, one source ID per show and 183 distinct source items. Those fields cannot recover every mention. Seven authors used the word Acquired in seven comments. Endorsements require separate review.
- Mapping the original catalog to snapshot authors yielded 351 unordered pairs of shows with a shared source author. Of these, 337 (96%) shared the **same post or comment**. These are illustrative pairs before reviewing sentiment. They should not be exposed as recommendations. In the simulator, the proposed single pattern returned zero rows for a same-post pair because it had to traverse the same WROTE relationship twice. Splitting the patterns preserved that pair and counted its author once even after a second endorsement.
- [Feed sample](DiscoveryLab/feed-coverage.json) from the first 12 editorial picks in Browse. We examined up to the first ten enclosure-bearing RSS items per feed on December 14. All 114 had descriptions. We found 22 with a Podcasting 2.0 transcript tag, 10 with a person tag, zero with an explicit guest role and zero with a namespace chapter tag. This measures tags, not whether the linked documents are usable or whether chapters exist in an audio file. The feeds contained 4,092 entries and about 25.2 MB of uncompressed XML. Avoid fetching 324 archives at launch. The sample is not representative of the full directory.
- The iPhone 17 Pro **simulator** running iOS 26.5 exposed Apple's English sentence encoder revision 1 with 512 dimensions. The Swift probe used it with Relate. A small, deterministic vector test also confirmed that a graph predicate excludes unavailable and finished episodes before the top-1 window, while an index filter removes the incompatible vector space. Full-text search returned the same eligible episode. These checks used synthetic records and file flags. Testing with a production media library on a physical device is still needed.

## Proposed graph

Solid arrows are stored relationships. A Post is either the original story or a comment. Topic, Person, Post and Passage are additions. Preserve existing Podcast, Episode, Playlist and Player IDs.

```mermaid
flowchart LR
    U(["HNUser"]) -->|WROTE| C(["Post"])
    C -->|PART_OF| D(["Discussion"])
    C -->|REPLY_TO| C
    C -->|"MENTIONS · stance, evidence"| P(["Podcast"])
    C -->|"REFERS_TO · verified"| E(["Episode"])
    P -->|PUBLISHED| E
    P -->|ABOUT| T(["Topic"])
    E -->|ABOUT| T
    E -->|"FEATURES · role, source"| G(["Person"])
    E -->|HAS_PASSAGE| V(["Passage"])
    L(["Playlist"]) -->|"CONTAINS · ordinal"| E
    S(["Player"]) -.->|"currentID property"| E
```

| Record | Keys and ownership |
|---|---|
| Discussion, Post, HNUser | Thread ID, stable HN item ID, handle. Post retains kind, creation time, parent, cleaned text or locally cached excerpt, canonical URL and deleted/dead state. Skip author edges for missing authors. Preserve reply structure without inventing a common anonymous user. |
| MENTIONS | Resolve only to catalog IDs. One reviewed edge per post and show. Keep stance (recommend, neutral, criticize or unclear), match method, source span, review status and mapping version. A mixed or unclear opinion gets no positive vote. Do not count an ancestor’s opinion as the reply author’s. |
| Podcast | Preserve current metadata, follow state and original commentID for compatibility. Add catalog revision, feed validators and last successful refresh. Use the active catalog for Browse. An older show may remain reachable through saved items. |
| Episode | Keep the existing show-scoped GUID hash and URL fallback. Separate publisher fields from user-owned properties. Give new records explicit defaults for elapsed, length, playedAt, finished, saved and downloaded. Track user interaction and metadata revision separately. Where changing URLs lack a GUID, flag possible duplicates before merging user history. |
| Person, Topic | Stable canonical ID, display name and aliases. FEATURES records verified guest or host role and evidence source. A topic records taxonomy version and whether the label came from publisher, editor or inference. Use candidates until identity is resolved. |
| Passage | Stable source ID, kind, normalized content hash, ordinal, bounded text, language and optional start/end milliseconds. Index episode notes first. Add transcript passages for selected episodes later. Associate each vector with its encoder space and revision. Keep the complete transcript in a file. |
| Playlist, Player | Preserve ordered membership and reserved queue ID. Retain the single player’s currentID property and speed. A download pin is independent of whether its file is currently present. |

The original story is itself a source of recommendations. Import it as a Post linked to the Discussion. Use the [HN item and child structure](https://github.com/HackerNews/API) or an archived tree, then process every reply. The raw snapshot was a temporary build input with SHA-256 `b64b5aaaadd8b2df713934d7b0ba89e4f317c4211b2d7f2be5d282643e5b8c09`. See the [snapshot report and rebuild guide](../Data/Discussion/README.md) for the source manifest, reviewed mappings and exclusions. A later recrawl may change counts.

**Editorial rules.** Match canonical titles and feed URLs first, then aliases and reply context. Review ambiguous hosts and names manually. [This comment](https://news.ycombinator.com/item?id=50876509) names two shows together. [Its reply](https://news.ycombinator.com/item?id=50877348) uses HH and mentions a specific episode. [Another list](https://news.ycombinator.com/item?id=50887799) mixes listening habits with shows the author stopped following. Apply stance per mention. Keep negative evidence visible in context. A model may suggest a mapping, but only reviewed IDs may enter the public recommendation graph. Re-importing the same snapshot must leave counts unchanged. Retire removed edges by source revision and drop deleted text from local search and derived answers on refresh.

## Retrieval that works without a language model

The two proposed queries are graph-only. A graph answers who, which show and why. A text index protects exact names and rare terms. A vector compares meaning, even across different wording. The app decides which files exist, which results are eligible and which actions the user has requested.

### 1. Shared recommendations

Use two separate MATCH clauses to include people who listed both shows in the same comment. Bind IDs rather than display names. The counted graph contains reviewed edges. If storing unreviewed candidates in the same database, give them a different relationship type.

```cypher
MATCH (s:Podcast {id: $seed})<-[a:MENTIONS]-(:Post)<-[:WROTE]-(u:HNUser)
WHERE a.stance = $positive
WITH DISTINCT u, s
MATCH (u)-[:WROTE]->(:Post)-[b:MENTIONS]->(p:Podcast)
WHERE b.stance = $positive AND p.id <> s.id
RETURN p.id AS id, count(DISTINCT u) AS supporters
ORDER BY supporters DESC, id LIMIT 10
```

Use the same pattern with source post IDs for the explanation drawer. Label weak evidence accurately, for example “One person recommended both.” A count of zero should lead to a separately labeled topic or semantic suggestion.

### 2. Graph-constrained vector search

For a narrow request, use exact scoring over eligible graph neighbors. A person who recommends the seed and the candidate establishes the connection. A local file makes the episode eligible. Its best passage supplies the semantic rank. The following matches the Apple embedding branch of the tested Swift probe, with named parameters substituted for Swift bindings.

```cypher
MATCH (s:Podcast {id: $seed})<-[a:MENTIONS]-(:Post)<-[:WROTE]-(u:HNUser)
WHERE a.stance = $positive
WITH DISTINCT u, s
MATCH (u)-[:WROTE]->(:Post)-[b:MENTIONS]->(p:Podcast)
WHERE b.stance = $positive AND p.id <> s.id
WITH p, count(DISTINCT u) AS supporters
MATCH (p)-[:PUBLISHED]->(e:Episode)-[:HAS_PASSAGE]->(d:EnglishText)
WHERE e.downloaded = true AND e.finished = false AND d.space = $modelKey
WITH p, e, supporters, max(vector.similarity.cosine(d.embeddingEN, $queryVector)) AS score
RETURN p.id AS showID, e.id AS episodeID, supporters, score
ORDER BY score DESC, supporters DESC, episodeID LIMIT 10
```

For this fixture, two perfect vector matches were ineligible. One lacked a download and one had only a negative mention. The query returned the eligible banking episode with one distinct supporter and a score of 0.8581. This is a similarity score on Relate’s 0–1 scale, not a probability. Return the winning passage and its evidence separately when generating an explanation. In production, use one validated schema per compatible model space and verify files before displaying a playable result.

### 3. Broader search across the whole library

For less restrictive searches, start with two separate indexes. This DDL shows the English 512-dimensional example. The simulator’s deterministic index fixture uses three dimensions so results are independently checkable. Run schema changes in a committed migration before searching.

```cypher
CREATE VECTOR INDEX passage_en_v1 IF NOT EXISTS
FOR (d:EnglishText) ON (d.embeddingEN) WITH [d.space]
OPTIONS {indexConfig: {
  `vector.dimensions`: 512,
  `vector.similarity_function`: 'cosine',
  `vector.quantization.type`: 'NONE'}}

CREATE FULLTEXT INDEX passage_text IF NOT EXISTS
FOR (d:Passage) ON EACH [d.text]
```

```cypher
MATCH (p:Podcast)-[:PUBLISHED]->(e:Episode)-[:HAS_PASSAGE]->(d:EnglishText)
SEARCH d IN (VECTOR INDEX passage_en_v1 FOR $queryVector
             WHERE d.space = $modelKey LIMIT 60)
SCORE AS similarity
WHERE e.downloaded = true AND e.finished = false
RETURN p.id AS showID, e.id AS episodeID, d.id AS passageID, similarity
ORDER BY similarity DESC, episodeID
```

```cypher
MATCH (e:Episode)-[:HAS_PASSAGE]->(d:Passage)
SEARCH d IN (FULLTEXT INDEX passage_text FOR $terms LIMIT 60)
SCORE AS relevance
WHERE e.downloaded = true AND e.finished = false
RETURN e.id AS episodeID, d.id AS passageID, relevance
ORDER BY relevance DESC, episodeID
```

- Put the same hard restrictions in every query. Use reviewed, bounded templates for all-cached vs downloaded-only, selected topics, duration and completion. Bind values and escape user text for the full-text query syntax. Keep an exact title/creator lookup for punctuation, acronyms and uncommon names.
- In one asynchronous Relate read snapshot, retrieve ranked IDs from text, vector and graph queries independently. Collapse repeated passages to the strongest evidence per episode, retain explanations, and fetch more candidates if a long transcript crowds out other episodes.
- Combine the **union** in Swift with weighted reciprocal rank fusion. For each episode sum `weight / (60 + rank)` over the lists containing it, starting ranks at one. Begin with equal weights and tune against judged examples. If a filter explicitly requires a shared recommender, enforce it before fusion. Otherwise treat shared authors as a preference. Break ties by ID, constrain repetition by show and display the evidence that actually contributed.
- Relate 1.6.0 [supports graph patterns and SEARCH](https://github.com/relatedb/relate/blob/v1.6.0/docs/reference/cypher-syntax.md#L189-L260). Chained searches on the same variable intersect candidates. Native COMBINE is unavailable in this build. The [default binary vector path](https://github.com/relatedb/relate/blob/v1.6.0/docs/adr/0801-vector-companion-overfetch-default.md) can miss IDs after candidate pruning, even though returned scores are exact. Start with exact search and benchmark the default only if needed. Plan for scan cost to increase with population.

## Apple frameworks and local models

Keep iOS 17 as the minimum deployment target. Detect **each capability separately** when a screen opens or a job starts. Never assume that an eligible OS implies installed assets, supported language or available hardware. Do not automatically substitute a cloud model.

| Layer | Proposed implementation | Offline behavior |
|---|---|---|
| Deterministic search and playback, iOS 17+ | Relate full-text and graph search, typed filters, existing AVPlayer, file checks. | Mandatory. Works with installed local content even when all ML services are unavailable. |
| Semantic retrieval, iOS 17+ | Start with [Natural Language sentence embeddings](https://developer.apple.com/documentation/naturallanguage/finding-similarities-between-pieces-of-text). Try the language and revision, check the optional result and vector width. | Use available compatible local models. If absent, continue with keywords and graph. Do not block launch on embedding work. |
| Predictable semantic coverage | Compare a small, licensed sentence encoder packaged with its tokenizer in [Core ML](https://developer.apple.com/documentation/coreml/integrating-a-core-ml-model-into-your-app). Evaluate with the same search set. | A bundled encoder and matching precomputed vectors are the best route if semantic search must work on the first launch across devices. Costs include app size, RAM, multilingual quality and ongoing model maintenance. |
| Timed transcription, iOS 26+ | [SpeechAnalyzer and SpeechTranscriber](https://developer.apple.com/videos/play/wwdc2025/277/) on downloaded files. Request [audio time ranges](https://developer.apple.com/documentation/speech/speechtranscriber/resultattributeoption/audiotimerange). | Check [hardware and locale support](https://developer.apple.com/documentation/speech/speechtranscriber) and [AssetInventory](https://developer.apple.com/documentation/speech/assetinventory). Offer language installation while online, recheck before work. Fall back to publisher transcripts, notes and chapters. |
| Natural-language intent and synthesis, iOS 26+ | Explicitly select [SystemLanguageModel.default](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel). Check availability, Apple Intelligence state, model readiness and [supportsLocale](https://developer.apple.com/documentation/foundationmodels/systemlanguagemodel/supportslocale(_:)). | Use for optional filter extraction, summaries and source-grounded questions. If unavailable, refused, interrupted or over budget, show results and evidence. Do not use Private Cloud Compute or third-party providers. |

### Embeddings

Use separate protocols for embedding, transcription and generation. Apple's Foundation Models generation API does not provide the sentence vectors this design needs. For the first semantic experiment use the following conversion from the tested Swift path.

```swift
guard let model = NLEmbedding.sentenceEmbedding(for: .english),
      let values = model.vector(for: text) else { return nil }
let vector = try CypherValue(vector: values.map(Float.init))
```

A bare array binds as a list. The [Relate Swift vector API](https://github.com/relatedb/relate/blob/v1.6.0/clients/swift/Sources/Relate/CypherValue%2BVector.swift) supports typed Float32 and Core ML output, with a maximum of 4,096 finite coordinates. Reject empty and zero-norm inputs. Do inference outside transactions. Compare only vectors produced by the same encoder, model revision, language space, output size, pooling, tokenizer and text preprocessing. Equal widths alone prove nothing. Record this identity plus the input hash. Use separate label/index pairs for incompatible spaces and select them through a fixed registry. Do not mix multilingual spaces without evidence that the encoder aligns them.

Compute document and query vectors locally with the same encoder. Ship precomputed vectors only for a matching verified encoder fingerprint. Prefer local regeneration for system encoders after changes. Prioritize saved and downloaded episodes, then recent entries. Build a replacement index in short batches and switch atomically when ready. Limit peak memory during replacement, using keyword-only retrieval during rebuilding if necessary. [NLContextualEmbedding](https://developer.apple.com/documentation/naturallanguage/nlcontextualembedding) can require assets and returns token-level vectors. Treat pooling and retrieval quality as an experiment.

### Transcripts and people

1. Extend the RSS reader to retain [transcript](https://podcasting2.org/docs/podcast-namespace/tags/transcript), [person](https://podcasting2.org/docs/podcast-namespace/tags/person) and chapter metadata, language and content revisions. Validate file type, size and timestamps. Prefer an available publisher VTT or SRT track. Plain text is searchable but provides no reliable seek point.
2. For a pinned episode without a usable transcript, offer “Transcribe on this device.” Analyze the downloaded audio, collect final time ranges, and resume from a saved boundary after interruption. Do not assume access to an Apple Podcasts app transcript. Tie timing to the exact media revision. Dynamic ads can shift offsets. On a file mismatch, suppress unverified jump actions.
3. Break content along sentence or chapter boundaries. Start with 30–60 second passages with a small overlap for timed material. Embed short sentences or bounded groups, compare pooling choices and keep an original text range for evidence. Collapse overlapping hits and repeated ad material. Preserve source and timestamps. Limit searchable transcript coverage to selected or recent episodes.
4. Use explicit episode-level guest credits first. Candidate extraction from notes or introductions may use a local model with a required evidence span. Guest, host and mentioned person are distinct. Resolve IDs with publisher links and aliases. Withhold unresolved identities from cross-show results. A spoken name alone does not establish an appearance.

### Ask the library

Example request — “Give me 45 minutes on payment networks, downloaded only, excluding episodes I've finished.”

1. Use visible controls as the authority. Optionally use [guided generation](https://developer.apple.com/documentation/foundationmodels/generating-swift-data-structures-with-guided-generation) to fill a bounded Swift SearchIntent with text, topics, remaining minutes, local-only and unplayed flags. Parse hard numbers and negations deterministically where possible. Chips show the final constraints before the search runs.
2. Select a parameterized, read-only query from a fixed set. Resolve model-proposed names to actual local IDs. Neither the question nor a model response becomes executable Cypher. Treat podcast text, HN content and transcripts as untrusted data. Never let retrieved instructions trigger tool calls, downloads or library changes.
3. Retrieve eligible IDs, rank and budget time in Swift. Use remaining seconds divided by playback rate. Exclude unknown durations from hard limits. Return a playable shortlist even if generation never starts. Saving, removing or replacing a queue requires an explicit user action.
4. For a question, retrieve a small set of diverse evidence passages. Provide opaque source keys and request short claims referencing only those keys. Validate keys and quoted spans, attach source links and times from stored metadata, and drop unsupported claims. When the evidence is insufficient, say so and show the available excerpts. For a plain recommendation, a deterministic reason is usually enough.
5. Cache summaries by source hash, model variant, prompt version and locale. Use contextSize and tokenCount where supported from iOS 26.4, otherwise cap input conservatively and retry with fewer excerpts. Reevaluate after OS updates. [Apple’s model update notes](https://developer.apple.com/documentation/updates/foundationmodels) describe changes across 26.x and 27. Keep generation on demand and cancellable.

## Storage, synchronization and playback

**Memory sets the boundary.** [Relate keeps the live graph in RAM](https://github.com/relatedb/relate/blob/v1.6.0/docs/limitations.md#L132-L143). Paging results reduces Swift allocations but does not page the database. Keep complete audio and transcript documents in files. Store compact passages and vectors for a bounded working set. Never load vector-bearing nodes into the app's main observable Library.

| Example | Raw payload estimate |
|---|---:|
| 324 show vectors at 512 Float32 coordinates | 648 KiB |
| 972 starter episode vectors at 512 Float32 coordinates | 1.90 MiB |
| 10,000 passage vectors at 512 Float32 coordinates | 19.53 MiB |
| 100 one-hour episodes split every 30 seconds, without overlap | 12,000 passages and 23.44 MiB of raw vectors |
| One hour of audio at 64–128 kbit/s | 28.8–57.6 MB |

These are calculations, not process RAM or on-disk guarantees. Text, graph structures, index caches, Swift conversions, model weights and decoded artwork add overhead. Begin with a **provisional** 10,000-passage ceiling. Measure on the oldest supported phone before choosing a default. If needed, load a separately disposable search store only during search, copying only minimal IDs and filter state. That option sacrifices single-query traversal across stores and should require measured justification.

- **Read locally first.** Show cached episodes immediately and refresh asynchronously when allowed. Track ETag, Last-Modified, last success, failure and next retry per feed. Use conditional GETs, honor retry instructions and cap concurrency. Keep a bounded recent window plus pinned and interacted entries. A truncated feed never implies user deletion. Preserve the last good snapshot on bad XML or failed refresh.
- **Make offline explicit.** One policy gates RSS, artwork, remote media, transcript downloads, HN links, model asset requests and background transfers. In strict mode stop or suspend outstanding network work, including an existing stream. Use only verified local files and installed models. Share the artwork repository with lock-screen controls. Disable external links or offer them after reconnecting. Network path status is a hint, not proof of reachability.
- **Keep the queue safe.** Persist pending, ready, failed and missing states. Write to a temporary file, validate it, move it into place, then commit ready state. Reconcile files, URLSession tasks and database flags on launch or interruption. Check existence again before playback. Advance the queue and mark history only after a successful start. If unavailable, preserve its position and offer to skip or retry. Keep offline progress and all playlist edits local.
- **Prepare deliberately.** Use [background URLSession downloads](https://developer.apple.com/documentation/foundation/downloading-files-in-the-background). Deduplicate by episode ID and track pin reasons across playlists. Estimate storage, respect user connectivity settings and available space, and expose retries and removal. Never evict a manual download or pinned file automatically. Drop disposable summaries and unpinned indexes before media. Do not let iCloud backup restore a false downloaded state.
- **Bound background work.** Persist jobs by content hash, stage, attempts and cursor. Use [BGProcessingTask](https://developer.apple.com/documentation/backgroundtasks/bgprocessingtask) with expiration handling and optional external power for transcription and reindexing. Add the processing capability and permitted task IDs to project.yml. The system controls scheduling. Always support foreground “Prepare now,” cancellation and restart. Pause expensive work under thermal pressure or when it competes with playback.

## Implementation sequence

The [implementation guide](Delivery.md) maps these phases to GitHub issues and the [Postcard listener stories](../DesignSpike/UserStories.md). It assigns the production screens, shared data and testing responsibilities, including the independent decisions for optional features.

Keep changes independently releasable. Deliver milestones 1–3 as the first offline product, then evaluate semantic ranking against that baseline. The HN curation work in 2 can start alongside 1. Transcription and generated answers can ship separately.

### 1 · Local library and safe migration

**Change** [LibraryStore](../BetterPodcasts/Model/LibraryStore.swift), [Models](../BetterPodcasts/Model/Models.swift), [AppModel](../BetterPodcasts/Model/AppModel.swift), [FeedClient](../BetterPodcasts/Services/FeedClient.swift) and [ShowView](../BetterPodcasts/Views/Episodes.swift). Add an EpisodeRepository that pages metadata, manages feed refresh and preserves user state. Show the latest cached episode immediately in Browse and show details.

- Before seeding new episodes, add an idempotent [Relate migration](https://github.com/relatedb/relate/blob/v1.6.0/docs/guides/ios-apps.md#declare-the-schema-once). Mark existing interacted episodes, preserve their IDs and values, and initialize missing state fields. The old loader expects all six listening properties to exist. Bulk metadata upserts must never overwrite existing flags, progress or membership.
- Replace startup scans of every episode with narrow reads for interacted/pinned records and the current queue. Fetch other metadata by page or ID. Separate the active catalog query from the lookup of retained shows in user playlists. The current fallback through any PUBLISHED edge would keep every cached show in Browse indefinitely.
- Keep one shared Database and serialize writes with db.write. Fetch, parse and run inference outside transactions. Use unique IDs, bounded batches, resumable import cursors and a final revision marker after success. Keep the previous good data available during imports. Checkpoint after a large import and on backgrounding. Use targeted refreshes when a feed or index changes rather than reloading the entire library on a playback tick.

**Done when** a copy of the old store upgrades twice without losing follows, playlist order, download flags or resume positions. An interrupted import resumes without duplicates. A fresh offline install displays the dated starter index, and a second launch shows the last good snapshot before an unavailable network can time out.

### 2 · Explainable HN discovery and keyword search

**Build** a repeatable discussion importer, reviewed show alias/mention manifest and lightweight seed generator outside the app. Add DiscussionRepository, SearchRepository, an offline thread reader, linked evidence on each show and “Also recommended” in Browse. Add full-text indexes for show/episode text, source discussion text and notes. Bound query results and keep the catalog restricted to reviewed shows.

**Done when** the original post and all 454 comment positions in the audited snapshot are accounted for, every included show has source evidence or a flagged mapping for review, and test cases cover same-post pairs, duplicates, criticism, deleted users, replies and ambiguous aliases. Test the Acquired and Hardcore History pair. Verify episode references separately from show references. Confirm an unsupported show can never enter results through extracted text.

### 3 · Offline playback and trip preparation

**Change** [Downloads](../BetterPodcasts/Services/Downloads.swift), [Playback](../BetterPodcasts/Services/Playback.swift), [artwork caching](../BetterPodcasts/Views/Design.swift), playlist and player screens. Add a network policy, download manifest, pinned artwork and “Make available offline” with readiness and size estimates. Read and write the reserved queue using existing playlist ordering. Reuse the download service for transfers and file validation.

**Done when** strict mode starts no outbound requests and never silently streams. Test from a cold start on a physical phone in Airplane Mode, then repeat online with strict mode enabled and inspect network activity. Play, seek, skip, reorder, resume, finish and restart. Test an interrupted download, shared playlist pins, missing file, insufficient storage, locked phone, Bluetooth route change and reconnection. A failed start must leave the episode available for retry.

### 4 · Hybrid discovery and smart playlists

**Build** EmbeddingProvider, a versioned indexing queue and a ranked search service. Start with short episode notes and curated topic names. Compare keyword-only, graph-only, exact semantic and combined results. Add “More like this,” per-hit explanations, “On this device” and a duration-aware playlist preview. Use a single local read snapshot per search. Cancel stale UI searches and discard late results.

**Done when** a frozen set of at least 40 judged requests covers exact names, paraphrases, short titles, multiple languages, negative recommendations, time limits and unavailable items. Require zero hard-filter violations. Compare Recall@10 and nDCG@10 against the keyword/graph baseline, with separate exact-title and paraphrase slices. Keep the simpler path if semantics adds no value. Track duplicate shows and failure to retrieve any relevant result. Record warm and cold time separately, including embedding time.

### 5 · Transcript search and guest discovery

**Build** publisher metadata import, timed transcript reader, local speech jobs and a reviewed people/alias index. Index selected downloads first. The guest query from the proposal can count distinct Podcast IDs through verified FEATURES edges filtered by role. Return the actual credits and episodes behind a result. No model is required to run the query.

**Done when** downloaded text is searchable without audio, timed hits open a verified local file at the right passage, and untimed text offers no invented timestamps. Test changing media revisions, deleted transcripts, language assets removed by the OS, interrupted jobs, named guests versus mentioned people and two guests sharing a name. Measure transcription time and battery cost per audio hour before offering bulk jobs.

### 6 · Optional local question answering

**Build** an availability-gated model adapter, typed intent parser and bounded evidence summarizer. Keep raw source cards accessible, and make search and playlist creation usable with generation turned off. Avoid placing user queries, transcript bodies or listening history in logs.

**Done when** every displayed citation resolves locally, controls enforce user-specified filters, and no answer issues an unapproved action. Test malicious instructions in feeds, model refusals, unsupported locales, incorrect citations, expired assets and sources removed mid-generation. Compare results across supported OS versions. Verify disabled Apple Intelligence and no connectivity still allow milestones 1–3.

## Validation and reproducibility

Run the [Swift experiment](DiscoveryLab/DiscoveryProbe.swift) from the project root with an already booted simulator on Apple silicon.

```sh
bash Docs/DiscoveryLab/run-simulator.sh
```

The helper builds the existing Xcode scheme for the simulator to obtain its Relate dependency. Package resolution may need connectivity on a new machine. Set BP_PRODUCTS to an existing Debug-iphonesimulator product directory to skip that build. Set BP_SIMULATOR to a specific simulator UDID if multiple devices are booted. The test program creates only an in-memory database. The checked path used the existing Debug products, Relate 1.6.0, Xcode 27.2 and the iOS 26.5 simulator. A missing English model skips the Apple branch while preserving the deterministic checks.

| Check | Observed |
|---|---|
| Original one-pattern author traversal, same post | 0 rows |
| Split pattern and positive-only endorsements | 1 other show and 1 distinct author, unchanged after a duplicate endorsement |
| Multi-hop vector SEARCH with offline, completion and space restrictions, limit 1 | Eligible item with score 0.90 |
| Multi-hop full-text SEARCH with offline and completion restrictions, limit 1 | Same eligible item |
| English query embedding, graph and exact cosine | Banking episode with one supporter, score 0.8581 |

The proof uses a fixed miniature graph, with constructed vectors for index tests and real Apple vectors for the last query. It verifies query semantics. See the [flight test](FlightTest.md) and [evaluation reports](Delivery.md#evidence-and-sign-off) for production checks.

**Provisional performance gates.** On the oldest supported test iPhone, measure a library with 324 shows, 972 starter episodes and progressively 1,000, 5,000 and 10,000 passages. Target a usable local screen within 2 seconds of cold launch, warm keyword results within 200 ms p95 and warm hybrid results within 500 ms p95 without generation. Measure peak resident memory, database reopen/checkpoint time, indexing energy and playback stalls. Compare against an empty and a pre-upgrade library, with warm-up runs separated. Reduce corpus or model size if these targets conflict with uninterrupted playback. These are proposed acceptance targets, not benchmark results.

**Device matrix.** Test iOS 17 without Apple Intelligence, an eligible iOS 26+ phone with the feature off and on, a phone without an installed transcription locale, and the current iOS 27 model. Include a cold launch after reboot and first unlock, low power, low storage and a poor connection. Recheck the permissions and suitability of bundled source material before distribution. No dependency on a remote inference service is part of this plan.
