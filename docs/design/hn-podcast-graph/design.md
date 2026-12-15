# Ask HN podcast graph

## Destination

A reproducible Python pipeline uses Neo4j GraphRAG to capture every show and episode candidate in a fresh [Ask HN discussion](https://news.ycombinator.com/item?id=50876124), delivering a standalone Relate `.rl` file and a notebook of findings on recommendations and discussion dynamics using Neo4j Graph Data Science (GDS).

## Scope

Cover the original “Best podcasts of 2026?” story and every nested reply in the new capture. A reader can trace a show or episode back to the item that mentioned it, see competing interpretations and inspect the evidence behind a finding. The year identifies the conversation. It imposes no release date filter on the episodes.

Keep the project in its own top-level directory alongside [BetterPodcasts](../../../BetterPodcasts/). It owns its dependencies, input handling, graph and results. Leave the [Xcode targets](../../../project.yml), release resources, listening library and app behavior unchanged. Integrating results into Discover, downloading audio and importing unrelated feed archives are outside this design.

## What exists

The [December 14 review](../../../Data/Discussion/README.md) explains why the app’s existing resources cannot answer this research question. These historical figures are context only. The pipeline does not read them or use them as acceptance targets.

| Evidence | What it establishes |
| --- | --- |
| [Manifest](../../../Data/Discussion/2026-12-14/manifest.json) | The capture contained the story, 454 comment positions and 357 contributors. The repository has the source digest. Rebuilding that exact capture requires the original private archive. |
| [Show review](../../../Data/Discussion/2026-12-14/Review.md) | The app has 318 shows and 518 reviewed post/show links. Only 261 links express a positive opinion. The release omits usernames and comment text. |
| [Span ledger](../../../Data/Discussion/2026-12-14/review.csv) | Of 60 quarantined spans, 28 were unresolved or outside the catalog and 14 were potential episode references across ten posts. The seed has no verified episode links. |
| [Snapshot builder](../../../scripts/discussion/build.py) | The builder requires an active catalog ID for approved mentions and holds all episode candidates back. A new analysis needs its own extraction and identity rules. |

[Item 50877348](https://news.ycombinator.com/item?id=50877348) illustrates the coverage problem. A reply can use a show abbreviation, mention a particular episode about Visa and refer to a whole series about the Mongols. A series reference alone cannot identify each installment. A separate app design on `codex/hn-episode-mentions` addresses listener navigation. This project has no dependency on that work.

## Decisions

### Keep the analysis separate

The [app catalog](../../../Docs/adr/0002-discussion-catalog.md) requires a verified public audio feed. Its [discussion import](../../../Docs/adr/0009-discussion.md) serves a reviewed release. Those filters can hide evidence relevant to a study of the entire conversation. The pipeline must run without building the app or opening [BetterPodcasts.rl](../../../Docs/adr/0003-on-device-library.md). No listener data enters the study.

### Deliver the analyzed graph in Relate

Use [Neo4j GraphRAG for Python](https://neo4j.com/docs/neo4j-graphrag-python/current/user_guide_kg_builder.html) for graph construction. Include a real GDS analysis in the completed run. Keep the resulting data and analytical findings accessible in a [single Relate file](https://github.com/relatedb/relate#readme) after any analysis services have stopped. Delivering only a Neo4j instance would leave the reader dependent on a running service.

### Start from a fresh, independent capture

Follow the [Hacker News API](https://github.com/HackerNews/API) from item `50876124` through each item’s ordered children. Record the start and end of the crawl, source, item hashes and a digest for the frozen capture. A live crawl spans an interval. Compare observed IDs with the advertised comment count and report differences. Preserve each item’s HN ID, parent, sibling position, availability and time when known. Track unavailable or deleted positions explicitly. Retain children even when a parent is missing. Account for retrieval failures separately from items with no mentions.

No catalog, show IDs, review labels, episode leads, starter feeds, seed files or app code serve as inputs, benchmarks or fallbacks. Seeding extraction from an existing list would bias discovery toward shows the app can play. Replaying a frozen capture should distinguish changes in extraction from later changes on HN.

### Retain uncertainty and check publisher evidence

Use a hosted language model through GraphRAG to extract show and episode mentions from the public text. Provide enough parent context to interpret replies. Attribute each mention and stance to the post that expresses it. Keep evidence for every candidate, including alternatives, unresolved names, indirect descriptions, links, and references to shows without a public feed. A graph containing only verified entities would erase difficult cases.

Separate three questions for each mention.

1. **What did the author mean?** Record the source item, span or link, context used, candidate identity, confidence score and basis for the score.
2. **Does the proposed show or episode exist?** Match against public publisher pages or feeds. Preserve source URLs, check results and dates independently of confidence. A real episode can be the wrong match for the comment. Record inconclusive checks and failures.
3. **How did the author feel about it?** Assess a recommendation, criticism, neutral reference or unclear stance per target. A reply can criticize one show while recommending another. Praise for an episode alone conveys no view about the full show.

Keep the capture and model responses needed for reproducibility outside version control. Rebuild the graph from frozen evidence without paying for identical model requests. A fresh extraction is a new run. Treat HN text and model output as data. Only the pipeline can decide which checks to perform and what to write.

### Answer two sets of questions in the notebook

Use a single analysis notebook with executed findings, supporting tables or charts, source links and caveats. It should open the finished file and explain results without rerunning extraction. A separate generated report is outside scope.

| Lens | Questions | Interpretation |
| --- | --- | --- |
| Recommendations | Which shows do distinct people recommend together? Which clusters and bridges appear? | Distinguish shared support from mere co-mention. Repeated posts by one contributor must not inflate support. |
| Discussion | Which shows and specific episodes prompted the most conversation? Where do contributors agree or disagree? | Separate mention volume, distinct contributors, replies and expressed stance. A reply alone provides no evidence of agreement. |

Show coverage and uncertainty alongside the findings. Interpret the analysis as evidence about this one conversation. Its participants do not represent all listeners.

## Design for review

### Evidence model

A mention is one reference in a post. A candidate is one interpretation of that reference. Keeping the two separate lets a reader see which alternatives compete, count the reference once and follow it back to the source. The same candidate target can occur across several posts.

| Graph path | Meaning |
| --- | --- |
| `(Capture)<-[:PART_OF]-(Post)-[:REPLY_TO]->(Post)` | The root has no parent. Each accessible reply keeps its parent ID, order and time. |
| `(Contributor)-[:WROTE]->(Post)-[:HAS_MENTION]->(Mention)` | Each span belongs to one source item. The contributor is optional. Missing authors never share a synthetic identity. |
| `(Mention)-[:USES_CONTEXT]->(Post)` | A parent or ancestor helped interpret the reference. Its mentions do not become the reply’s claims. |
| `(Mention)-[:CANDIDATE]->(target)` | One edge per possible show or episode, carrying confidence, method, reason and resolution status. Keep unresolved targets explicitly provisional. |
| `(Show)-[:PUBLISHED]->(Episode)` | A specific installment belongs to this publisher’s show. Keep uncertain parentage separately until supported. |
| `(target)-[:EVIDENCED_BY]->(Source)` | Evidence for a show or episode. Publisher page or feed, retrieval time and digest. A publisher can confirm an entity without confirming what an author meant. |
| `(Show)-[:CO_RECOMMENDED]->(Show)` | One edge per unordered pair, stored in stable ID order. Its weight counts distinct shared supporters. |

Assign stable keys independently of database internals. Use the capture digest and HN ID for a post, add normalized character offsets and a target kind for a mention, and retain the normalization version. Prefer a persistent publisher or directory ID for a show, with a canonical feed or publisher page as fallback. Scope an episode’s GUID or canonical episode URL to its show. Keep conflicting IDs separate. Provisional IDs are tied to the source mention and hypothesis so unrelated guesses cannot collapse into one node. A series without an identified installment stays a series-level reference. Do not expand it to every episode.

### Measures for the notebook

Count one stance per post and target. Repeated spans in one post count once. Conflicting statements on the same target in that post become mixed. For each identified contributor, collect distinct shows with explicit positive endorsements. For each unordered pair in that set, add one to its shared support. Keep an audit path to the supporting posts. Report each show’s supporter count and each pair’s intersection over union alongside the raw weight. Large recommendation lists create many edges, so compare the strongest links with and without the most prolific lists.

For the main network, keep shows with no shared recommendations visible. Use [connected components](https://neo4j.com/docs/graph-data-science/current/algorithms/wcc/) to describe fragmentation, [weighted Leiden](https://neo4j.com/docs/graph-data-science/current/algorithms/leiden/) for communities and [unweighted betweenness](https://neo4j.com/docs/graph-data-science/current/algorithms/betweenness-centrality/) for potential bridges. Raw shared support measures strength. Treating it as a shortest-path distance would make stronger ties longer. Report component sizes, singleton count and how many edges have only one supporter. If little connects, report that sparsity and avoid assigning meaning to arbitrary cluster labels.

In the discussion analysis, rank shows and episodes separately by distinct posts and contributors. Show stance distributions. Report direct replies to posts mentioning a target as context, alongside the subset where the reply addresses that same target. Only compare agreement and disagreement for explicit positive or critical stances on the same resolved target by distinct known contributors. Count a parent/reply/target combination once. Keep neutral, unclear and mixed cases visible outside the agreement denominator. Link examples to their HN items. Do not add overlapping reply totals across shows or infer that every reply discusses everything in a list.

### Worked example

In a synthetic thread, Ada recommends shows A and B twice. Bea recommends A in one post and B in another. Cal criticizes B and recommends C. One reply praises an interview that could be either of two episodes of B.

- The A–B link has weight **2**. Ada contributes once, and Bea’s separate posts still count together.
- Cal adds a critical mention of B and one supporter of C. There is no B–C recommendation link. C remains visible as an isolate.
- The reply adds one episode mention with two scored alternatives. It never creates two confirmed episode mentions or another endorsement of B.

### Run and export checks

| Check | Expected result |
| --- | --- |
| Project independence | Run from the proposed `HNPodcastGraph/` directory with only its own environment, configuration and inputs. No access to the iOS project, the reviewed catalog or the original review files is needed. |
| Coverage | Account for every discovered ID and every extraction response. A failed call, a missing post and a successful extraction with zero mentions have distinct outcomes. Surface unresolved references and publisher lookup failures in the notebook. |
| Source accuracy | Every candidate has a source item, supporting span or link, score and reasoning. Test repeated titles across shows, abbreviations resolved by a parent, a series without an installment, and two plausible matches for one mention. |
| Replay | Resume interrupted work from recorded results. With identical frozen inputs, compare canonical IDs, relationships, counts and analysis results. Record model, prompt, schema, dependency and algorithm versions. Compare graph content independent of database file layout. |
| Portability | Close all writers, move the single file to an empty directory and reopen it read-only. Recreate notebook tables and charts without network access, model credentials, the capture cache, Neo4j or access to the iOS project. |
| Failure | Reject incomplete extraction, missing GDS results, broken references and partial exports. Preserve the last good file. Separately report ambiguity and unavailable publisher evidence as valid research outcomes. |

Before implementation, record the durable dependencies, hosting and data handling choices under the [repository’s decision process](../../../Docs/adr-vault.md). This design leaves the app’s accepted decisions intact.

## Open decisions

These are proposals for review. The source scope, use of a hosted model, scored alternatives and both notebook questions above are settled.

| Question | Proposal | Reason |
| --- | --- | --- |
| Where does the project live? | Use `HNPodcastGraph/` with a locked Python environment, its own README, pipeline, tests and `Analysis.ipynb`. Generate `hn-podcasts-2026.rl` locally. | A top-level project can be copied and run independently. |
| Which system owns the graph? | Use the [GraphRAG pipeline](https://neo4j.com/docs/neo4j-graphrag-python/current/user_guide_pipeline.html) and a custom `KGWriter` over [embedded Relate](https://pypi.org/project/relate-db/). Run [Neo4j with GDS in Docker](https://neo4j.com/docs/graph-data-science/current/installation/installation-docker/) temporarily. | The standard Neo4j writer followed by a full export would duplicate all source content. With a dedicated writer only the analytical projection crosses databases. |
| What source data travels with the file? | Keep public text and handles in the local research file, use source links and aggregate results in the notebook and exclude the file from Git. | Context helps readers audit classifications offline. A smaller export with pseudonymous contributors and links would reduce the material retained. |
| Which hosted service? | Start with the GraphRAG OpenAI integration. Configure the model and run budget. Send only public text and necessary context, omitting author fields. | One provider keeps replay and cost accounting manageable. |
| Which claims drive results? | Use only unambiguous, publisher-verified matches for headline results. Compare against a broader scored set. | This exposes the sensitivity of findings to uncertain matches without interpreting a model score as a calibrated probability. |
| What needs review during a run? | Complete automatically, permitting optional recorded corrections. | Required manual review of every case would prevent unattended runs. Corrections preserve the original hypotheses and can be replayed. |

Under this proposal the analysis sends only stable show IDs and weighted pairs to a dedicated Neo4j instance. Stream metrics back by show ID. Reconcile the complete ID set, make the analysis settings and projection digest queryable, then validate the closed file before replacing a prior export. Neither the notebook nor the final file depends on a live Neo4j service.

## Research for planning

- Check the chosen versions of the [GraphRAG components](https://neo4j.com/docs/neo4j-graphrag-python/current/api.html) and Relate with a small fixture covering multiple candidate targets and repeated mentions. Confirm that IDs survive close and reopen.
- Check that a [Neo4j GDS installation](https://neo4j.com/docs/graph-data-science/current/installation/) can analyze the intended projection and return scores keyed to the correct shows, including isolates. Establish which results repeat exactly on identical inputs.
- Measure extraction coverage and publisher resolution on the new capture, including replies that need context. Separate misses, ambiguous interpretations, unavailable evidence and failed calls. Historical app counts cannot establish recall.
