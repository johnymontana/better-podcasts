---
type: adr
area: library
date: 2026-12-16
name: 0037-schema-publication
status: proposed
tags:
  - migration
  - persistence
  - relate
title: Checkpoint schema changes in a private copy before publishing the library
REFERENCES:
  - "[[adr/0004-library-migration]]"
  - "[[adr/0012-local-text-search]]"
  - "[[adr/0022-local-embeddings]]"
---

# 0037: Checkpoint schema changes in a private copy before publishing the library

## Context

Relate 1.6.0 publishes the checkpoint manifest before the derived schema
mirror inside a single-file store. A termination between those writes after
adding an index can leave a complete checkpoint that fails verification on
every open. A background checkpoint can coincide with the first search setup.

## Decision

Before handing out the shared writer, validate the existing library and its
version through Relate. Keep the source under a read lease while copying the
whole bundle, including its write-ahead log, to a private sibling. For a new
library start with an empty sibling. Apply the library constraints and
[ADR-0012](./0012-local-text-search.md) text indexes there. Include the
[ADR-0022](./0022-local-embeddings.md) vector schema only on explicit opt-in.
Checkpoint, close and reopen the candidate read-only through Relate. Verify
the version and catalog before atomically publishing it at the original path.

Keep the resumable listener migration from
[ADR-0004](./0004-library-migration.md). Publish revision two after the
schema is durable and listener migration is complete. The active writer
performs data changes only, including deferred search backfill. Stage future
schema changes the same way. Leave audio and media metadata in place.

## Alternatives considered

Deferring scene checkpoints cannot protect automatic checkpoints or a force
quit. Replacing a failed store with an older backup risks dropping committed
listener changes. Editing bundle internals would bypass engine validation.

## Consequences

Every launch checks the source read-only before taking the writer lease.
An upgrade also needs temporary space. Older builds that support only
revision one will refuse an upgraded library. On failure, retry from the
authoritative path. A leftover staging file is never a recovery source.
If the original already fails verification, preserve it and surface the
bounded error. The Swift binding has no supported repair for such a bundle.
Test interrupted publication and retry, including verified offline audio,
queue order and progress. Check launch cost on hardware.
