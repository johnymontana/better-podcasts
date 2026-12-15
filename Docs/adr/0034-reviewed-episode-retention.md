---
type: adr
area: library
date: 2026-12-15
name: 0034-reviewed-episode-retention
status: accepted
tags:
  - feeds
  - offline
  - persistence
title: Retain current reviewed listings across publisher refreshes
REFERENCES:
  - "[[adr/0004-library-migration]]"
  - "[[adr/0008-feed-refresh]]"
  - "[[adr/0011-offline-mode]]"
  - "[[adr/0014-trip-pins]]"
  - "[[adr/0031-reviewed-episode-evidence]]"
  - "[[adr/0033-joint-publication]]"
SUPERSEDES:
  - "[[adr/0008-feed-refresh]]"
---

# 0034: Retain current reviewed listings across publisher refreshes

## Context

The [approved D1, D2 and L1 design](../../docs/design/hn-episode-mentions/design.md)
needs older listings to survive a short feed or an upgrade after a publisher
refresh. The listener may never have interacted with those episodes.

## Decision

Keep conditional refresh, deadlines, concurrency limits, ordering and ordinary
retention under [ADR-0008](./0008-feed-refresh.md). Also list each exact
`(show, episodeID)` with at least one active listed association under
[ADR-0031](./0031-reviewed-episode-evidence.md) and
[ADR-0033](./0033-joint-publication.md), including possible matches.
Apply this even when the show already has a feed revision. Require the
active show and its `PUBLISHED` relationship to the matching episode.
Readability still includes interacted episodes.

Merge known and incoming listings. Keep the newest 100 plus listener protections
and the reviewed set, even on a shorter feed. Prefer publisher metadata for
the same ID, including corrections to a GUID's enclosure. A changed URL
without a GUID gets a separate identity. Recheck verified links on listing
changes. Refresh cannot promote a possible match or restore withdrawn evidence.

Group unavailable sources within the revision by show and public publisher
reference. Display their reviewed label and source with no episode, media,
save or queue action. For all groups keep each supporting post's certainty.
One confirmed source places the target in the confirmed section once. Order
each section by the first qualifying source in thread preorder, then span
start and ID or publisher. Retain explanations on possible sources.

Withdrawal removes the source immediately at publication. Drop special
retention with the last qualifying source. Keep any ordinary starter, feed
window or independent protection. Never convert review-only retention into
permanent feed membership. Preserve follows, progress, saved state, history,
current player, ordered playlist and queue membership and file identity under
[ADR-0004](./0004-library-migration.md), and [ADR-0014](./0014-trip-pins.md)
pins. Listing metadata cannot confer interaction or download status. Browsing
and queuing start no transfers. Verify files at use and honor
[ADR-0011](./0011-offline-mode.md) for external navigation.

## Alternatives considered

Marking listings as saved would edit the listener's library. Keeping the
whole feed would grow storage without a bound and still miss older episodes.

## Consequences

The review bounds extra metadata. Verify over 100 newer entries, short feeds,
publisher corrections and removal of one then all sources. Reopen and refresh
again to check that old links stay gone and listener edits survive.
