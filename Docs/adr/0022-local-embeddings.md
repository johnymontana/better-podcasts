---
type: adr
area: discovery
date: 2026-12-14
name: 0022-local-embeddings
status: accepted
tags:
  - embeddings
  - offline
  - persistence
  - relate
  - search
title: Publish optional local vectors for one compatible notes generation
REFERENCES:
  - "[[adr/0010-reviewed-topics]]"
  - "[[adr/0011-offline-mode]]"
  - "[[adr/0019-note-passages]]"
---

# 0022: Publish optional local vectors for one compatible notes generation

## Context

Listeners can search cached notes even when language assets are missing.
Two encoders with the same output width can assign different meanings to
every coordinate. A publisher correction or interrupted rebuild can also
leave a plausible but obsolete match.

## Decision

Keep semantic retrieval opt-in for evaluation. Start with installed Natural
Language sentence embeddings for English. Never request an asset download
or send text off device, including under [ADR-0011](./0011-offline-mode.md).
Bind finite, nonzero Float32 vectors only to the registered 512-dimensional
English index. Use exact cosine without quantization. Require the same
encoder, revision, language, width, tokenizer, pooling and normalization
for the query, published generation and every scored row.

Finish publishing searchable text under [ADR-0019](./0019-note-passages.md)
before optional inference. Reuse the selection, checkpoints and cancellation
controls. Give notes priority, then canonical topic names from
[ADR-0010](./0010-reviewed-topics.md) within the remaining budget. Keep
one derived vector per stable source in separate nodes. Count staging and
obsolete vectors against the same maximum as passage slots. Reclaim sources
outside the selection before adding replacements. Reuse matching normalized
text hashes only in a compatible space.

Encode outside library transactions. Commit each batch with its cursor
after checking the source revisions. Withhold semantic results during
replacement. Publish a single complete generation atomically and validate
current text and topic membership when reading. Missing languages have
no vectors. Encoder failure leaves the published text and graph usable.

## Alternatives considered

Keeping two full vector generations can double peak memory in a resident
library. Storing a vector on every episode bloats ordinary library reads.
A remote encoder would depend on connectivity and disclose publisher text
and listener queries.

## Consequences

Existing libraries need no listening-state migration. Only an opted-in
preparation creates the index. A full selection can leave no topic slots.
Verify same-width revision changes, corrections, power loss, missing assets
and offline reopens before evaluating recall, latency and memory on devices.
