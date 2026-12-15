---
type: adr
area: library
date: 2026-12-14
name: 0021-time-limited-mixes
status: accepted
tags:
  - downloads
  - offline
  - playback
  - queue
  - search
title: Budget verified remaining audio and confirm the reviewed mix
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0014-trip-pins]]"
  - "[[adr/0015-episode-eligibility]]"
---

# 0021: Budget verified remaining audio and confirm the reviewed mix

## Context

A traveler has a fixed listening window. A publisher length or an earlier
playback measurement may refer to different audio. Progress, speed, the
queue and the files can change while a confirmation is visible.

## Decision

Build locally from [ADR-0015](./0015-episode-eligibility.md) with downloads
required. Rank by shared positive endorsements for an optional seed, then
keyword score for an optional phrase, then ascending stable episode ID.
Accept a ranked sequence from any future evaluated ranker through the same
selector. Keep each ID once. Take the first fitting item from each show in
rank order, then revisit deferred items in rank order. Skip overlong items.

Check the file under [ADR-0006](./0006-media-manifest.md). Require a known
length and measure the current file for the budget. Reject invalid or stale
resume positions. Count a replay from zero if completed episodes are enabled.
Divide remaining audio seconds by the current playback rate and compare
against the remaining budget before each addition. Round only for display.

Keep the preview in memory. On explicit confirmation, check the reviewed
inputs, including queue order, listening records, speed and verified files,
again. A change requires a fresh review. Save one named playlist or replace
the reserved queue in order through [ADR-0003](./0003-on-device-library.md).
Neither starts playback. Queue changes retain the pin rules in
[ADR-0014](./0014-trip-pins.md).

## Alternatives considered

Rounding to minutes before selecting can admit an overrun. Searching every
possible combination costs more on large libraries and can displace the
highest ranked episodes. Silently substituting a new mix during confirmation
could replace the queue with episodes the listener never reviewed.

## Consequences

A mix may leave spare time. Show that gap and why episodes were skipped.
Local media checks cost time, so cancel superseded requests. No new persisted
fields, models or network services are required. Check fractional resumes,
file loss, changing speed and progress, then reopen the library and compare
both destinations and shared progress.
