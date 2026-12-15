---
type: adr
area: discovery
date: 2026-12-14
name: 0019-note-passages
status: accepted
tags:
  - offline
  - persistence
  - relate
  - search
title: Publish bounded episode notes as resumable passage generations
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0012-local-text-search]]"
  - "[[adr/0014-trip-pins]]"
  - "[[adr/0015-episode-eligibility]]"
---

# 0019: Publish bounded episode notes as resumable passage generations

## Context

The graph of [ADR-0003](./0003-on-device-library.md) lives in memory. A
listener can stop preparing a trip or lose power between batches. Preparing
derived text must preserve phrase search, listening state and verified files.

## Decision

Start with one local notes passage per episode, ordinal zero. Keep the
4,096-character limit of [ADR-0012](./0012-local-text-search.md). Link the
episode to a Passage by HAS_PASSAGE. Store kind, stable source and passage
IDs, text, language (und when unknown), SHA-256 of the normalized bounded
input and generation. Keep documents, vectors and jobs out of the observable
library. Keep full transcript documents in files when supported.

Save a bounded, ordered source selection and the source revisions with an
IndexJob. Prefer explicit trip selections, manual downloads, pins and saved
episodes before recent listings. Commit stage, attempt and cursor progress
with short batches. Recheck source revisions before publication. Exclude
missing, unreadable and replaced text immediately. Apply the same filters as
[ADR-0015](./0015-episode-eligibility.md) to both episode and passage hits.

Count all active and staged passages together against a configurable maximum
of 10,000. Restore the bounded episode field from publisher metadata while
reclaiming prior passages in batches. Leave episode full-text search working
during staging. Switch the generation marker only after the entire selection
commits. Compact redundant episode notes in restartable batches after the
switch. Keep the episode title and fallback notes outside the working set.
Rebuild from the source after interruption, invalidation or loss of derived data.

Foreground preparation and resumption work offline. Background processing is
opportunistic. Honor stop, expiration, low power, heat and playback pressure
between batches. Preserve trip ownership and file checks from
[ADR-0014](./0014-trip-pins.md). Never evict audio to make space for text.

## Alternatives considered

A separate full library copy increases peak memory and complicates deletion.
Replacing the only searchable copy before a rebuild completes could strand a
listener without results after background expiration.

## Consequences

Reclaiming old passages first spends extra writes to bound peak memory.
Ranking may change when switching indexes. Restart affected pages. Exercise
tiny batches, corrections, pressure, cancellation and repeated offline opens.
Measure resident memory and playback on hardware before increasing coverage.
