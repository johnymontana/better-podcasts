---
type: adr
area: discovery
date: 2026-12-14
name: 0009-discussion
status: superseded
status_note: Retain the tree and show review. Replace the episode evidence and publication rules.
tags:
  - hacker-news
  - offline
  - persistence
  - relate
title: Publish the reviewed discussion by revision and retain missing positions
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0008-feed-refresh]]"
  - "[[adr/0031-reviewed-episode-evidence]]"
---

# 0009: Publish the reviewed discussion by revision and retain missing positions

## Context

A show’s original comment ID may lead to withdrawn text. Replies can still
be useful, even on a fresh offline install. A reviewed episode reference
may predate the first local listing for that episode.

## Decision

In the shared store of [ADR-0003](./0003-on-device-library.md), give every
Post its HN item ID, sibling ordinal, time when known and availability.
Include the original story. Link each Post to its Discussion with PART_OF
and replies to their parent with REPLY_TO. HNUser numbers identify groups
only inside a revision. Create WROTE only for known authors of present posts.
Keep deleted or unavailable positions without author, text or evidence.

Use the catalog commentID to locate a source. The only links back to shows
are reviewed matches to active IDs under [ADR-0002](./0002-discussion-catalog.md).
One MENTIONS per post and show carries stance, method, span and optional
approved context. A mention alone confers no endorsement. Package only the
compact seed. Keep external navigation to the original HN item explicit.

Keep independently verified references on the source as VERIFIED_FOR
links to the catalog show with stable episode ID and publisher evidence.
Materialize REFERS_TO only for the exact locally available episode. Recheck
on listing changes from [ADR-0008](./0008-feed-refresh.md) so eviction and
later refresh can remove and restore that link without fabricating episodes.

Stage posts and evidence in bounded transactions keyed by seed revision.
Resume from the committed offset. Publish the complete revision in one
transaction. Readers must scope every result to that revision and the active
catalog. Purge retired and abandoned positions, author groups, incident
edges and derived data in bounded batches. Retry cleanup on reopening.
Derived records must share this ownership and invalidation boundary.
Leave follows, episodes, playback and playlist membership untouched.

## Alternatives considered

Opening a browser for every source loses offline context. Editing posts in
place exposes mixed reviews on interruption. Matching episode titles would
make a plausible name sufficient to link unrelated audio.

## Consequences

Staging temporarily costs a second copy. Existing libraries acquire the new
graph without changing listener data. Verify interruptions, repeated imports,
withdrawals before and after a feed check and missing authors on reopened
libraries. Until review releases context, readers see the item’s position
and available replies.

## Later references

[ADR-0031](./0031-reviewed-episode-evidence.md)
keeps the tree and show evidence, separates possible matches and ties listed
references to the matching starter.
