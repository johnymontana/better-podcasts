---
type: adr
area: offline
date: 2026-12-14
name: 0014-trip-pins
status: proposed
tags:
  - downloads
  - offline
  - persistence
title: Save each confirmed trip scope and reconcile its audio pins
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0011-offline-mode]]"
---

# 0014: Save each confirmed trip scope and reconcile its audio pins

## Context

A traveler can prepare two lists and a show with overlapping episodes. A queue
can advance during playback. Changing the selection to inspect another list
should never cancel a transfer or trigger a large unplanned download.

## Decision

Save the confirmed episode IDs, scope, sync time and cancellations with the
library in [ADR-0003](./0003-on-device-library.md). Older libraries have no
trip plans. A playlist pin follows its stable ID through renames and reordering.
Removing members releases their pins. Deleting the list releases the scope.
Up Next works the same way, retaining an advancing episode while it is current.
Show pins cover a confirmed snapshot of the newest 1–20 available listings.
Changing the selector or preview has no effect. Confirming a new show window
replaces just that show's snapshot. New playlist members need confirmation
before joining a preparation.

Reconcile the committed plans against [ADR-0006](./0006-media-manifest.md)
before resuming transfers at launch and after edits. Keep a single file and
task per episode. Attach every surviving reason before releasing obsolete ones.
Cancel preparation releases this scope's unfinished requests. Preserve its
completed files and remember the skipped IDs for retry. Removing a pin releases
the whole scope. For an individual file, show the reasons and release only
the selected one. Other pins, including manual downloads, remain independent.
Delete or cancel only after the final reason is released.

Use local metadata first. Only the foreground preparation action starts missing
transfers. Show system connectivity preferences and respect the strict
switch from [ADR-0011](./0011-offline-mode.md). Last sync is the time of the
last confirmed scope check. Estimate space from known lengths or a nominal
128 kb/s when duration is available. Label unknowns and recheck free storage
before dispatch. Count playable time only for verified audio, using remaining
duration at the selected rate. Optional assets never gate audio.

## Alternatives considered

A rolling window could evict a chosen episode on feed refresh. Treating every
copy as manual would lose cancellation and ownership across shared lists.

## Consequences

A crash between the plan transaction and file work requires a reconciliation
pass on reopen. Retry starts only missing work. Test overlapping scopes,
interrupted transfers, edits and relaunch with a fake clock and capacity.
Verify offline playback and real background transfers separately on hardware.
