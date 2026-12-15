---
type: adr
area: library
date: 2026-12-14
name: 0004-library-migration
status: accepted
tags:
  - migration
  - persistence
  - relate
title: Version the library and separate listener state from publisher metadata
REFERENCES:
  - "[[adr/0003-on-device-library]]"
---

# 0004: Version the library and separate listener state from publisher metadata

## Context

In the library described by [ADR-0003](./0003-on-device-library.md), every
episode was created by listener activity. Caching a feed will also create
episodes the listener has never touched. A player or download can retain an
older copy of an episode while its publisher corrects the listing.

## Decision

Use Relate's `(:RelateMigration {key: 'schema_version'}).version`. An absent
marker means revision zero. Validate it before schema changes. Refuse a
malformed or newer library and surface the error without replacing files.

For revision one, mark existing episodes `interacted = true` in bounded,
serialized transactions on the shared database. Only process unmarked nodes.
Publish the revision after every batch commits, before accepting new imports
or listener actions. After interruption, reopen the same store and repeat
unfinished work. Leave show-scoped GUID or audio URL identities, `PUBLISHED`,
`CONTAINS.ordinal`, the reserved queue, follows and player settings intact.

Feed and seed writers own episode metadata including title, enclosure and
publisher duration. They may update those fields without touching listener
state or list membership. An interaction can supply metadata when creating
an episode. Thereafter a player or transfer callback can only change listener
state. Commit related edits and ordered membership together. Absent `elapsed`,
`length` (observed playback duration) and `playedAt` mean zero. Absent
`finished`, `saved` and `downloaded` mean false.

Metadata alone leaves an episode outside the launch library. Load interacted
episodes and those pinned by a playlist, Up Next or the current player.
History requires a positive `playedAt`. Browse uses the active catalog.
Retain show details for library entries and follows even after removal.

## Alternatives considered

Inferring activity from progress would lose unplayed queue entries. A single
transaction over the entire library would have to repeat all work after
interruption. Copying whole episodes with each save could undo a feed refresh.

## Consequences

Old libraries pay a one-time batch cost offline. Partial progress is visible
only to migration until publication. Test by interrupting publication, retrying,
checkpointing and reopening, then comparing listener state and relationships.
Verify that newer stores remain intact and late callbacks preserve corrections.
