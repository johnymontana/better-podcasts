# Ask HN podcast graph

## Destination

An independent pipeline uses Neo4j GraphRAG to build a Relate graph of all shows and episodes mentioned in [Ask HN: Best podcasts of 2026?](https://news.ycombinator.com/item?id=50876124), analyzes it with Neo4j Graph Data Science (GDS) and exports the results in one queryable `.rl` file.

## Scope

Cover the original story and its nested replies. A reader should be able to trace a show or episode back to the item that mentioned it and inspect the basis for a graph result.

Keep the project in its own top-level directory alongside [BetterPodcasts](../../../BetterPodcasts/). It owns its dependencies, input handling, graph and results. Leave the [Xcode targets](../../../project.yml), release resources, listening library and app behavior unchanged. Integrating results into Discover, downloading audio and importing unrelated feed archives are outside this design.

## What exists

The [December 14 review](../../../Data/Discussion/README.md) is a useful comparison point for coverage.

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

## Open decisions

- Which source revision defines coverage, and how should changes since December 14 be reconciled?
- What qualifies as a show or episode and how should uncertainty be represented?
- What extraction method should GraphRAG use, and what source material belongs in the export?
- Which analytical questions and accompanying outputs matter most?
- How should the pipeline transfer the graph to GDS and return results to Relate?
