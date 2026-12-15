---
type: adr
area: discovery
date: 2026-12-14
name: 0010-reviewed-topics
status: accepted
tags:
  - catalog
  - feeds
  - offline
  - relate
  - topics
title: Use reviewed topic IDs and inherit show evidence only for untagged episodes
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
  - "[[adr/0004-library-migration]]"
  - "[[adr/0007-episode-pages]]"
  - "[[adr/0008-feed-refresh]]"
---

# 0010: Use reviewed topic IDs and inherit show evidence only for untagged episodes

## Context

A show can cover different subjects each week. Some feeds omit categories
or use them for internal labels. The starter listings in
[ADR-0007](./0007-episode-pages.md) lack episode categories. A listener
should be able to filter those listings offline and recognize a topic
after its label changes.

## Decision

Bundle a small editorial vocabulary. Each Topic has a permanent ID, a
canonical label and reviewed aliases. A revision covers the vocabulary
and its mappings. Keep old labels as aliases when renaming. Retire IDs
without reusing them. A filter stores an ID and stays empty until reset
if that topic becomes unavailable.

Only active shows under [ADR-0002](./0002-discussion-catalog.md) can
supply evidence. Map the original Podcast.category by label or alias.
For a listed publisher episode, accept only explicitly mapped RSS item
or Atom entry categories. Keep bounded raw tags separate from reviewed
text so a later revision can reconsider them. Ignore unknown values.

Store direct ABOUT edges with their source and taxonomy revision. An
episode with any reviewed tags uses only those topics. Otherwise inherit
the show's topic at lookup time and identify it as inherited. A broad
show label is useful for finding an untagged episode but weaker than an
explicit match. Never present it as a publisher claim about that episode.

## Alternatives considered

Using display text as identity breaks saved filters on rename. Unioning
show and episode topics hides publisher corrections. Copying the show
edge onto every episode multiplies writes and obscures provenance.

## Consequences

Rebuild derived topics in bounded batches before exposing a changed
catalog or taxonomy. Retry an interrupted rebuild on open. Invalidate
derived text and cursors with the revision. Replace corrected and removed
links with the listing changes in [ADR-0008](./0008-feed-refresh.md).
Preserve listener state under [ADR-0004](./0004-library-migration.md).
Check upgrades and repeated imports on reopened stores, including unknown
tags, retired mappings and unchanged progress. No extra requests are needed.
