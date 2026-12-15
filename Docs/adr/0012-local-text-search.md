---
type: adr
area: discovery
date: 2026-12-14
name: 0012-local-text-search
status: accepted
tags:
  - offline
  - relate
  - search
title: Search local publisher fields and reviewed mentions in the library snapshot
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0007-episode-pages]]"
  - "[[adr/0008-feed-refresh]]"
  - "[[adr/0009-discussion]]"
  - "[[adr/0010-reviewed-topics]]"
---

# 0012: Search local publisher fields and reviewed mentions in the library snapshot

## Context

A listener may remember punctuation in a title, a few words in an episode
description or a reply. A publisher can correct a listing and review can
withdraw a source. A second copy of the library could continue to return
withdrawn text or show results for a retired show.

## Decision

Use versioned, synchronously maintained Relate full-text indexes in the
on-device graph of [ADR-0003](./0003-on-device-library.md). Index show
titles and creators, the first 512 characters of an episode title and
4,096 characters of its notes, and approved context on MENTIONS. Keep
the original publisher fields for display. Never index raw comments,
listening history or audio. Keep queries local and out of logs.

Prepare indexes after opening the library. Backfill missing bounded fields
in batches. The active catalog remains available for literal name and
creator lookup during preparation or after a failure. Update episode
fields with published metadata from [ADR-0007](./0007-episode-pages.md)
and changed listings from [ADR-0008](./0008-feed-refresh.md). Read
effective topics using [ADR-0010](./0010-reviewed-topics.md) at query
time so reassignment needs no copied topic text.

Read each page in one snapshot. Bind a literal phrase and apply active
catalog, episode visibility, topic and published discussion predicates
before paging. Return one result per episode with a matching excerpt.
A listing cannot establish that a local audio file is playable.

Follow [ADR-0009](./0009-discussion.md) for publication and purge. Discard
cached excerpts and refresh open readers on a review change. Restart pages
when the catalog, taxonomy, listings or discussion change. Never persist
result lists.

## Alternatives considered

Copying text to a separate search store would need its own atomic
publication and purge protocol. Scanning every description on each
keystroke scales with the size of the feed cache.

## Consequences

The bounded fields cost space and can omit late matches in long notes.
A new format needs a new index name and backfill. Retry interrupted work
on the same library. Verify corrected text, topic overrides, withdrawals,
cancellation, repeated preparation and reopen without modifying playback,
files or playlist order.
