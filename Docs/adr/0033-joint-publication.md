---
type: adr
area: library
date: 2026-12-15
name: 0033-joint-publication
status: accepted
tags:
  - migration
  - persistence
  - relate
title: Publish reviewed discussion evidence and its starter listings together
REFERENCES:
  - "[[adr/0004-library-migration]]"
  - "[[adr/0007-episode-pages]]"
  - "[[adr/0012-local-text-search]]"
  - "[[adr/0031-reviewed-episode-evidence]]"
  - "[[adr/0032-mentioned-episode-listings]]"
SUPERSEDES:
  - "[[adr/0007-episode-pages]]"
---

# 0033: Publish reviewed discussion evidence and its starter listings together

## Context

An interrupted upgrade could pair a new listing with a withdrawn post or
show an approved reference before its listing exists. The [approved D1 and
D2 design](../../docs/design/hn-episode-mentions/design.md) requires a
consistent local view through failure and retry.

## Decision

Keep the shared Relate database and listener ownership of
[ADR-0004](./0004-library-migration.md). Preserve the paging, capture-day
guard and staged episode metadata in [ADR-0007](./0007-episode-pages.md).
On the new format bind [ADR-0031](./0031-reviewed-episode-evidence.md)
to the exact catalog and [ADR-0032](./0032-mentioned-episode-listings.md)
starter digests. Compare the same digest bytes even where the existing
catalog marker uses Base64. Verify resource hashes and every listed
show/ID pair before publication. Decode outside write transactions.

Stage on unique episodes and revision-owned discussion data in bounded
batches. Commit offsets with each batch. Only resume offsets for matching
inputs. Restart changed inputs from zero. Keep pending fields and edges
invisible until publication. Reuse a matching published starter for a new
discussion. Never downgrade the capture or erase publisher corrections.

In one final `db.write`, recheck active catalog, digests and completion,
then publish `Player.seed`, capture day and `Player.discussion` together with
listing eligibility and resolved links. Readers require matching active
catalog, starter and discussion for coupled evidence. Retain a previous
complete set while valid. If the catalog no longer matches, hide incompatible
evidence and its special membership. Keep ordinary listings and library
access independent. Legacy seeds need no new markers or listener migration.

Read pages and revisions in one snapshot. Keep episode date and ID ordering.
Expire affected cursors, cancel stale reads and invalidate open sources,
thread rows and derived results on publication, including search under
[ADR-0012](./0012-local-text-search.md). Fold published fields and purge
abandoned stages, retired discussion data, edges and derived data in bounded
batches. Resume cleanup on reopen without changing visible results.

## Alternatives considered

Two publication commits leave a crash window even with serial startup.
One transaction over all inputs blocks listener edits and loses resumability.

## Consequences

Budget temporary storage for both versions. Distinguish local preparation,
failure with retry and a successful empty review. Interrupt between stages
on an existing library, reopen, finish and repeat. Test mismatches, a
discussion-only replacement, stale reads and edits during staging.
