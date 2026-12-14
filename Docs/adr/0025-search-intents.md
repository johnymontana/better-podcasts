---
type: adr
area: discovery
date: 2026-12-14
name: 0025-search-intents
status: proposed
tags:
  - offline
  - privacy
  - queue
  - search
  - topics
title: Review typed listening filters before using a suggested interpretation
REFERENCES:
  - "[[adr/0015-episode-eligibility]]"
  - "[[adr/0016-local-answers]]"
  - "[[adr/0021-time-limited-mixes]]"
---

# 0025: Review typed listening filters before using a suggested interpretation

## Context

A traveler can mean 45 minutes in total or 45 minutes per episode. Dropping
a negation, guessing a show or rounding a duration up could change what
plays or leave the listener stranded without audio.

## Decision

Parse explicit times and exclusions in Swift on every supported system.
Keep the total listening budget separate from the optional per-episode
limit. Match show names and topic labels or aliases against the active
catalog. Keep free text a bounded literal. Carry over listener controls
and show editable filters before applying them. Block unresolved or
unsupported constraints until the listener corrects the request or
explicitly chooses which filters to use.

Under [ADR-0016](./0016-local-answers.md), a separate tap can request
guided suggestions from the ready local model. Use only validated fields
traceable to the request. Give listener choices and explicit constraints
precedence. No prompt or suggestion is logged or persisted. A refusal,
interruption or invalid response leaves the manual controls available.

Use the read-only filters from [ADR-0015](./0015-episode-eligibility.md).
For a mix, require verified downloads and use the same preview and
confirmation as [ADR-0021](./0021-time-limited-mixes.md). Check the
individual cap against the verified remaining time too. A model has no
database, playback or mutation interface.

## Alternatives considered

Letting a generated query run directly could drop a constraint or access
unrelated data. A separate queue generator would have to duplicate progress,
file checks and protection against stale confirmations.

## Consequences

The deterministic grammar is limited. Some requests need editing. No new
service, model assets or library migration are required. Compare requests
with typed filters on local fixtures, including missing media and conflicting
limits. Cancel, save and reopen to check order and listening positions.
