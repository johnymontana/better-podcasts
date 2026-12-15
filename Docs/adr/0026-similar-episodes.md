---
type: adr
area: discovery
date: 2026-12-14
name: 0026-similar-episodes
status: accepted
tags:
  - hacker-news
  - offline
  - search
  - topics
title: Require local evidence for episode suggestions
REFERENCES:
  - "[[adr/0010-reviewed-topics]]"
  - "[[adr/0015-episode-eligibility]]"
  - "[[adr/0024-hybrid-retrieval]]"
---

# 0026: Require local evidence for episode suggestions

## Context

A listener finishing an episode can ask for similar episodes without typing a
phrase. An empty search across all listings would return unrelated results.
The listener also needs to know whether a recommendation concerns two shows
or a particular episode.

## Decision

Keep the origin episode separate from the selected recommendation seed show.
Default the show to the origin's show. Exclude the origin episode before
paging. For deterministic suggestions require a shared effective topic from
[ADR-0010](./0010-reviewed-topics.md) or a positive recommendation shared
with the selected show. Apply the listener's additional constraints under
[ADR-0015](./0015-episode-eligibility.md) even when the result is empty.

Resolve reasons in the result snapshot. Identify inherited topics and count
only distinct supporters with evidence for both shows. Keep local sources
readable without audio. A semantic match alone provides no endorsement.
Retain the model evaluation boundary in [ADR-0024](./0024-hybrid-retrieval.md).

## Alternatives considered

Using the seed title as a required phrase misses related episodes with
different names. Filling gaps with the next available download removes the
connection to the seed and silently changes the listener's request.

## Consequences

Some episodes have no suggestions. A listener can change the filters or start
a separate Search. No stored data or model is required beyond the existing
library. Check topic overrides, source navigation, late results and file
removal with offline mode enabled.
