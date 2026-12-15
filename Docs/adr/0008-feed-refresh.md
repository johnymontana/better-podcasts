---
type: adr
area: library
date: 2026-12-14
name: 0008-feed-refresh
status: superseded
status_note: Retain the refresh policy. Extend the set protected from trimming.
tags:
  - feeds
  - offline
  - persistence
title: Publish conditional feed updates per show and retain listener episodes
REFERENCES:
  - "[[adr/0004-library-migration]]"
  - "[[adr/0007-episode-pages]]"
  - "[[adr/0034-reviewed-episode-retention]]"
---

# 0008: Publish conditional feed updates per show and retain listener episodes

## Context

A publisher may correct an enclosure or truncate its archive while playback
and transfers still reference an older listing. Launching a request for
every show would waste battery and contact hundreds of publishers.

## Decision

Read local listings first. Check a show when opened in the foreground if
the last success is at least an hour old or missing. A pull can check sooner.
Share concurrent checks of one feed and load at most three feeds at once.
Send its validators only to that feed. Honor a publisher retry deadline even
on a manual pull. Otherwise wait five minutes after failure for automatic
checks and allow immediate manual retry.

Parse before writing. Commit changed listings with validators and success
time on the shared database. Reject obsolete responses. A conditional 304
updates freshness only. On failure keep the last usable revision and store
a short error and retry time. Keep the page order of
[ADR-0007](./0007-episode-pages.md), serving 30 entries by default and at
most 100 per page. Invalidate that show's cursor on listing changes.

Retain the newest 100 known episodes per refreshed show, plus every
interaction, playlist member, current, pinned, saved or downloaded episode.
Merge a short archive with known entries before trimming. Preserve listener
fields and file identity under [ADR-0004](./0004-library-migration.md).
A changed enclosure with the same show-scoped GUID remains one episode.
Without a GUID a different URL may be a duplicate. Keep it separate unless
independent evidence establishes identity.

## Alternatives considered

Replacing the entire list after every check loses older entries on a short
feed. Matching similar titles could attach progress to unrelated audio.
Keeping every untouched listing would grow storage without a bound.

## Consequences

The first check of an existing library is unconditional. Cached pages stay
available during outages. A show may keep old entries after a publisher
removes them. Exercise conditional responses, overlapping edits, retries,
retention and interrupted commits against reopened libraries.

## Later references

[ADR-0034](./0034-reviewed-episode-retention.md)
adds current reviewed listings to the existing retention rules.
