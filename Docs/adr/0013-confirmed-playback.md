---
type: adr
area: playback
date: 2026-12-14
name: 0013-confirmed-playback
status: proposed
tags:
  - offline
  - persistence
  - playback
title: Advance Up Next only after playback begins at the requested position
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0011-offline-mode]]"
---

# 0013: Advance Up Next only after playback begins at the requested position

## Context

A player can accept an item and fail while loading or seeking. A first clock
sample can be zero even when resuming. The listener may already have chosen
another episode when an earlier event arrives.

## Decision

Give each start a request ID. Recheck the local file using
[ADR-0006](./0006-media-manifest.md) and permit streaming only under
[ADR-0011](./0011-offline-mode.md). Restore paused metadata without a start.
Stage a playlist order once, including any shuffle. Until the intended item
is ready, its resume seek has succeeded and the player reports playing that
item, keep the previous episode, position, history and Up Next. Ignore events
for canceled or replaced attempts. A pending start cannot save progress.

On confirmation consume the request once. Apply the staged queue or remove
the started episode from the current queue. Commit that order, current ID and
listening record together under [ADR-0003](./0003-on-device-library.md).
An actual finish records completion once, independently of the following
start. Share this path across autoplay, direct actions and media commands.

On failure restore the previous playback state. Offer explicit Retry with
the same order and a fresh media check. Skip can discard a failed queued
item and try its successor. Never retry automatically.

## Alternatives considered

Committing at Play, item readiness or a rate change can lose a queue entry
without playing it. Rolling back after failure races later edits and cannot
repair a library reopened before the callback arrives.

## Consequences

The current episode can take longer to change. A crash while starting leaves
the last saved library intact. No new durable fields or network services are
needed. Exercise overlapping requests and failed seeks, then checkpoint and
reopen a disconnected library to check positions, history and order.
