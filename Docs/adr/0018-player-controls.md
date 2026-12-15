---
type: adr
area: playback
date: 2026-12-14
name: 0018-player-controls
status: accepted
tags:
  - playback
  - queue
title: Bind seeks and sleep timers to the current playback
REFERENCES:
  - "[[adr/0013-confirmed-playback]]"
  - "[[adr/0014-trip-pins]]"
---

# 0018: Bind seeks and sleep timers to the current playback

## Context

A lock-screen command or automatic advance can replace the audio during a
drag. A timer may wake after cancellation. A feed can report a duration for
media that cannot seek. Changing screens should leave playback intact.

## Decision

Use the same playback service for Now Playing, the mini player and media
commands. Offer the full scrubber only for a ready item with a known length
and a seekable timeline. A drag previews time locally. Apply its final seek
only to the same item, even when a new start has the same episode ID.
Keep the latest seek authoritative across asynchronous completion callbacks.

A timed pause follows the selected episode across pause and resume, including
interruptions. Changing the timer, finishing the episode or confirming a
different episode retires the old timer. An expiry during a new start may
prevent resuming the previous episode on failure. It cannot stop the candidate.
On relaunch restore paused and leave the timer off.

Ask before a playlist or shuffle replaces a nonempty Up Next, including lists
prepared under [ADR-0014](./0014-trip-pins.md). Use the same staged order and
confirmation as [ADR-0013](./0013-confirmed-playback.md). Playing the head of
Up Next in order simply advances it.

## Alternatives considered

Tracking a second position or timer in the sheet would lose updates when the
sheet closes. Matching a drag by title or episode ID could seek a restarted
item. A global timer could silence an unrelated episode.

## Consequences

A restored episode can show its saved time before the first Play, but
scrubbing waits for the media. No schema or network changes are needed.
Test late callbacks with local audio, a controlled clock, rapid replacement
and a reopened store. Verify system commands and interruptions on hardware.
