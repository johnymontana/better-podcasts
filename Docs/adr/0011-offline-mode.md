---
type: adr
area: offline
date: 2026-12-14
name: 0011-offline-mode
status: accepted
tags:
  - downloads
  - offline
  - playback
title: Gate every remote start on one persistent offline preference
REFERENCES:
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0008-feed-refresh]]"
  - "[[adr/0009-discussion]]"
---

# 0011: Gate every remote start on one persistent offline preference

## Context

A listener can be online while saving data or preparing for a trip. A background
session can outlive the app. Merely hiding network controls leaves several ways
to contact publishers, including restored transfers and lock-screen playback.

## Decision

Load one per-library preference before attaching any service, including on a
background launch. Keep the existing online default on upgrade. Both switches
control the same policy. Once requested, offline mode forbids new app-initiated
network requests, remote player items, transfer resumes and external handoffs,
regardless of connectivity. Check permission at dispatch, including for artwork,
publisher refresh, and any future transcript or model retrieval. Keep local
discussion navigation from [ADR-0009](./0009-discussion.md) available.

Persist the choice immediately. Show a transition while canceling and draining
foreground requests, detaching streaming media and suspending background tasks.
Reconcile against [ADR-0006](./0006-media-manifest.md) on cold launch too.
Acknowledge offline mode once the app has no outstanding foreground requests,
remote item or running transfer. iOS may finish delivering bytes already in
flight or continue work accepted before a terminated app can reattach.
This guarantee covers app starts. It cannot stop system traffic or work handed
off earlier to other apps.

Continue local playback. Preserve the streaming position, queue, transfer
intent and [ADR-0008](./0008-feed-refresh.md) retry deadlines. Restore a paused
episode as metadata only. A missing file needs an explicit recovery choice.
Returning online may resume still-pinned, pending transfers. Never replay a
canceled action, start a paused stream or follow a deferred link automatically.

## Alternatives considered

Reachability describes a route but says nothing about consent. Filtering HTTP
alone misses AVFoundation and external links. Canceling every download loses
progress and can cost battery and bandwidth when the listener reconnects.

## Consequences

Existing libraries need no database migration. An interrupted transition starts
closed on the next launch. Test connected cold starts, stale callbacks and both
switches with isolated request counters. Check actual traffic, background
suspension, media controls and interruptions separately on devices.
