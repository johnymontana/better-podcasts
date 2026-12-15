---
type: adr
area: engineering
date: 2026-12-15
name: 0036-hn-evidence-revisions
status: accepted
tags:
  - hacker-news
  - persistence
  - relate
title: Preserve the frozen study when reviewing missing mentions
REFERENCES:
  - "[[adr/0035-hn-research-graph]]"
---

# 0036: Preserve the frozen study when reviewing missing mentions

## Context

[ADR-0035](./0035-hn-research-graph.md) retains the original hypotheses and
supports recorded corrections. Choosing among those hypotheses cannot recover
an omitted reference. A change to publisher matching can also change the
graph derived from the same observations.

## Decision

The approved review scope is a separately identified revision of the
frozen study with the baseline retained. Verify the original export and
manifest against the frozen inputs before deriving the revision. Keep the
original capture, extraction outcomes, usage and observations unchanged.
Make no new source or model requests.

Bind additions to normalized source spans under the existing identity rules.
Keep their origin and reasons distinct from model evidence and overrides in
the portable graph. Apply the same publisher requirements to all candidates.
Missing support for a new lead leaves it provisional. A missing observation
from the original study invalidates the replay.

## Alternatives considered

Editing the extraction would erase evidence of omissions. Replacing the
original export would lose the comparison point when the resolver changes.
A separate review file alone would leave a moved graph unable to explain
its own results.

## Consequences

Keep the original private run and verified export to derive revisions.
Existing exports remain readable without migration. Each revised file
needs additional local storage and must independently pass the same
read-only verification before publication. This decision leaves the
player and its catalog unchanged.
