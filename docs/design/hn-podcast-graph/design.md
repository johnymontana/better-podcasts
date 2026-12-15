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

### Worked example for review

In a synthetic thread, Ada recommends shows A and B twice. Bea recommends A in one post and B in another. Cal criticizes B and recommends C. One reply praises an interview that could be either of two episodes of B.

- The A–B link has weight **2**. Ada contributes once, and Bea’s separate posts still count together.
- Cal adds a critical mention of B and one supporter of C. There is no B–C recommendation link. C remains visible as an isolate.
- The reply adds one episode mention with two scored alternatives. It never creates two confirmed episode mentions or another endorsement of B.

## Open decisions

- Where should the independent Python project live, and which hosted model should it target?
- What public source content belongs in the exported file and notebook?
- How should the pipeline score candidate matches and choose which ones enter the main analysis?
- Which GraphRAG writer and GDS deployment should connect the two stages?

## Research for planning

- Check the chosen versions of the [GraphRAG components](https://neo4j.com/docs/neo4j-graphrag-python/current/api.html) and Relate with a small fixture covering multiple candidate targets and repeated mentions. Confirm that IDs survive close and reopen.
- Check that a [Neo4j GDS installation](https://neo4j.com/docs/graph-data-science/current/installation/) can analyze the intended projection and return scores keyed to the correct shows, including isolates. Establish which results repeat exactly on identical inputs.
- Measure extraction coverage and publisher resolution on the new capture, including replies that need context. Separate misses, ambiguous interpretations, unavailable evidence and failed calls. Historical app counts cannot establish recall.
