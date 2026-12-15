---
type: adr
area: engineering
date: 2026-12-15
name: 0035-hn-research-graph
status: accepted
tags:
  - hacker-news
  - persistence
  - privacy
  - relate
title: Study Ask HN in an independent local research graph
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0009-discussion]]"
  - "[[adr/0016-local-answers]]"
---

# 0035: Study Ask HN in an independent local research graph

## Context

Studying [the conversation](https://news.ycombinator.com/item?id=50876124)
requires evidence even for ambiguous references and shows without public
feeds. The reviewed catalog and discussion in [ADR-0002](./0002-discussion-catalog.md)
and [ADR-0009](./0009-discussion.md) select material for listeners.
The maintainer approved the [research design](../../docs/design/hn-podcast-graph/design.md#approved-implementation-choices)
to answer a separate question about the whole discussion.

## Decision

Keep a locked Python project in `HNPodcastGraph/`. Start from a fresh HN
capture, including unavailable positions. Never seed or benchmark with app
inputs. Leave the library in [ADR-0003](./0003-on-device-library.md) and
the on-device model policy in [ADR-0016](./0016-local-answers.md) untouched.

Key posts by capture digest and item ID, mentions by post, normalization
version, span and kind, and provisional targets by mention and hypothesis.
Use publisher or directory identifiers for shows, falling back to canonical
feeds or publisher pages. Scope episode GUIDs or canonical URLs to the show.
Retain competing answers, confidence, stance and publisher evidence separately.
Use unambiguous publisher-verified matches for headline results and compare
a broader scored set. Preserve original hypotheses when recording corrections.

Use Neo4j GraphRAG with a configured OpenAI model and an explicit run budget.
Check the remaining budget before each attempt. Send only public post text
and necessary context, omitting author fields. Treat responses as data.
The pipeline controls lookups and writes. Keep captures, cached responses,
evidence and the graph with text and handles locally outside Git. Commit only
aggregate findings and source links from the run in the notebook.

Use a custom GraphRAG writer with embedded Relate. Send only stable show IDs
and weighted pairs to a temporary local Neo4j Graph Data Science instance
in Docker. Stream results back by show ID and remove the projection and
instance. Keep the settings and projection digest in the graph.

## Alternatives considered

Reusing the app catalog biases the study toward playable shows. Building
the full graph in Neo4j first would duplicate source content and require
a second export path. A server-only delivery would prevent offline reading.

## Consequences

Hosted extraction costs money and sends public text off the machine.
Preserve frozen results to replay without new calls. A fresh extraction
starts a new run. Keep credentials out of records and logs. Verify coverage,
references, all projected IDs including isolates and reproducible metrics.
Close the writer and check that the single `hn-podcasts-2026.rl` file opens
read-only in isolation before replacing the last good export. The notebook
can then read the graph without credentials, caches or a running service.
