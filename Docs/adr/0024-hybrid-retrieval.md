---
type: adr
area: discovery
date: 2026-12-14
name: 0024-hybrid-retrieval
status: accepted
tags:
  - embeddings
  - offline
  - relate
  - search
title: Evaluate independent episode rankings in one eligible library snapshot
REFERENCES:
  - "[[adr/0012-local-text-search]]"
  - "[[adr/0015-episode-eligibility]]"
  - "[[adr/0022-local-embeddings]]"
---

# 0024: Evaluate independent episode rankings in one eligible library snapshot

## Context

Listeners can describe a subject without knowing its title. A strong
semantic match can also be a finished episode, a listing without audio
or a show that a reader criticized. Combining reads across a refresh
could attach a passage or recommendation to a different result.

## Decision

Keep deterministic search as the default. Evaluate semantic and hybrid
ranking only with an explicitly supplied local encoder. Encode before
opening one library read snapshot. Check compatibility and publication
under [ADR-0022](./0022-local-embeddings.md). Fall back to the deterministic
ranking when encoding or the matching generation is unavailable.

Apply [ADR-0015](./0015-episode-eligibility.md) before choosing candidates
for any signal. Keep file checks outside the snapshot. Verify local audio
again before delivery and refill from eligible reserves. Score small
neighborhoods by exact cosine. For broader searches use the unquantized
index in the same space. Each episode earns one semantic rank from its
strongest eligible passage or effective topic.

For hybrid ranking, retrieve literal matches from
[ADR-0012](./0012-local-text-search.md), shared positive recommendations
and semantic candidates independently. Preserve exact names. Sum one
reciprocal of 60 plus the one-based rank per contributing list, break ties
by stable ID and defer repeat shows. Keep the winning source IDs with the
result. Never log requests or persist ranked lists.

## Alternatives considered

Requiring a phrase match in every list prevents paraphrase discovery.
Mixing raw text, graph and cosine scores assumes comparable scales.
Verifying only the final top result could hide an available episode.

## Consequences

Existing libraries need no migration. Evaluate exact names, paraphrases,
hard filters, evidence and concurrent refreshes on a frozen corpus.
Measure the extra local reads, memory and playback cost on devices before
enabling either ranking. Retain deterministic search if evidence falls short.
