---
type: adr
area: library
date: 2026-12-14
name: 0007-episode-pages
status: superseded
status_note: Retain paging and metadata ownership. Couple publication for reviewed episode seeds.
tags:
  - offline
  - persistence
  - relate
title: Publish a complete local episode revision before serving its pages
REFERENCES:
  - "[[adr/0004-library-migration]]"
  - "[[adr/0005-starter-catalog]]"
  - "[[adr/0033-joint-publication]]"
---

# 0007: Publish a complete local episode revision before serving its pages

## Context

The starter snapshot in [ADR-0005](./0005-starter-catalog.md) can change
which episodes appear and correct their dates or enclosures. An upgrade may
stop between writes while a listener edits Up Next or finishes a download.
Listeners must still be able to browse the previous snapshot.

## Decision

Identify a verified snapshot by its SHA-256 digest. Stage listings on the
unique show-scoped episodes in bounded transactions on the library database.
Commit the next offset with each batch. Preserve the previous metadata and
membership until the last batch commits the digest and UTC capture day.
Resume the same digest at its saved offset. A replacement starts at zero.
Never downgrade a published snapshot to an earlier capture.

Keep publisher corrections and the listener's fields and relationships
under [ADR-0004](./0004-library-migration.md). A seed may replace its own
metadata. Prefer existing publisher data when the seed has only a generated
label. The first user action promotes a listing to an interacted episode.
A listing alone provides no evidence of a local audio file.

Read a page and its revision in one read transaction. Order by publication
date descending, undated last, then ID ascending. A cursor belongs to a
show and revision. Restart at the first page if the revision changes.

## Alternatives considered

Replacing each visible row as it arrives changes page boundaries before
the revision is ready. Replacing the entire catalog in one transaction
holds the writer through the whole import and discards progress on exit.

## Consequences

A fresh install can show the first offline page after local publication.
Existing pages stay available during staging. Temporary extra metadata
costs space while replacing listings. Checkpoint after import and on
backgrounding. Test interruption, reopening, tied dates, missing listings
and listener edits during replacement. Ship only a reviewed snapshot.

## Later references

[ADR-0033](./0033-joint-publication.md)
retains page ordering and resumable staging while publishing reviewed
listings and discussion evidence together.
