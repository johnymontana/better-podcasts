---
type: adr
area: discovery
date: 2026-12-14
name: 0015-episode-eligibility
status: accepted
tags:
  - downloads
  - hacker-news
  - offline
  - search
  - topics
title: Apply the same episode constraints before selecting ranked results
REFERENCES:
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0009-discussion]]"
  - "[[adr/0010-reviewed-topics]]"
  - "[[adr/0011-offline-mode]]"
  - "[[adr/0012-local-text-search]]"
---

# 0015: Apply the same episode constraints before selecting ranked results

## Context

The closest text match may be finished, too long for a trip or missing its
file. A show recommended by the same reader may appear far below those hits.
Different ranking experiments need comparable eligibility and evidence.

## Decision

Give local search and its evaluation one typed episode request. Intersect
active, readable listings from [ADR-0012](./0012-local-text-search.md)
with any selected topics from [ADR-0010](./0010-reviewed-topics.md), unfinished
status, individual listening time limit, shared endorsement and audio scope.
Subtract resume time from known duration and divide by playback speed before
comparing unrounded seconds. A hard cap excludes unknown duration. The
playlist builder owns any total budget.

A seed can favor other shows. When sharing is required, count only distinct
contributors with reviewed positive mentions of both shows in the published
revision under [ADR-0009](./0009-discussion.md). Both mentions can come from
one post. Keep supporting items and matched text available for inspection.
Break score ties by stable episode ID.

On this device requires a current file check under
[ADR-0006](./0006-media-manifest.md). Continue past stale candidates until
the requested window fills or the matches run out. Keep filters set on a
miss. Choosing all results allows listings without audio and leaves the
network policy of [ADR-0011](./0011-offline-mode.md) unchanged.

## Alternatives considered

Filtering a fixed top ten can return no matches while eligible items remain.
Automatically including remote audio could consume data and make a list
unusable after departure.

## Consequences

Extra candidate reads and file checks cost time. Keep batches bounded and
cancel superseded requests. Queries stay local. Existing libraries need no
migration. Compare eligible IDs at different speeds and after file removal
across keyword, graph and combined ranking with models unavailable.
