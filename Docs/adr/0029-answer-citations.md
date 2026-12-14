---
type: adr
area: discovery
date: 2026-12-14
name: 0029-answer-citations
status: proposed
tags:
  - offline
  - privacy
  - search
  - transcripts
title: Present only attributed local extracts backed by current sources
REFERENCES:
  - "[[adr/0009-discussion]]"
  - "[[adr/0015-episode-eligibility]]"
  - "[[adr/0016-local-answers]]"
  - "[[adr/0027-transcript-passages]]"
---

# 0029: Present only attributed local extracts backed by current sources

## Context

A model can attach a genuine quotation to a claim that reverses its meaning.
The listener needs to inspect disagreements, follow replies and read the
original passage even when no model or audio is available. A source can
change between retrieval and selection.

## Decision

Build a small set of local excerpts from the visible search scope under
[ADR-0015](./0015-episode-eligibility.md). Keep publisher notes and saved
transcript cues distinct from the reviewed discussion. Include criticism
and reply context under [ADR-0009](./0009-discussion.md). Keep these cards
readable before, during and after any request.

Follow [ADR-0016](./0016-local-answers.md) for consent and cancellation.
Supply bounded untrusted text with opaque request keys, separately from
instructions. Give the model no tools. Require a key and an exact extract.
Reject a claim that differs from that extract. Display only the local
text with its local attribution. Derive every destination and time range
from the source. Leave interpretation to the reader.

Recheck source content and revision before publishing an answer. Invalidate
on withdrawal, replacement or changed eligibility. Open sources without
fetching media or artwork. Only the reader can offer a separate playback
action under [ADR-0027](./0027-transcript-passages.md).

## Alternatives considered

Accepting paraphrases with matching keys and quotations still permits
invented claims. Showing only a selected passage can obscure dissent or
make an ambiguous reply appear to stand alone.

## Consequences

The answer can highlight relevant wording but cannot summarize consensus.
A refusal, an unverified result or a missing source must leave the other
sources usable. No migration or persisted answer is needed. Test reversed
claims, prompt injection, stale keys and withdrawal during generation.
Repeat the citation journey with and without local audio.
