---
type: adr
area: offline
date: 2026-12-14
name: 0020-offline-artwork
status: accepted
tags:
  - downloads
  - offline
  - playback
title: Retain one bounded show thumbnail for prepared audio
REFERENCES:
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0011-offline-mode]]"
  - "[[adr/0013-confirmed-playback]]"
  - "[[adr/0014-trip-pins]]"
---

# 0020: Retain one bounded show thumbnail for prepared audio

## Context

System cache eviction can leave a downloaded show unrecognizable. A separate
lock-screen fetch spends bandwidth and can finish after a track change. Several
playlists and manual downloads can share one show.

## Decision

Give the app and system media controls one local-first source per library.
Key each cover by stable show ID and the catalog's full artwork URL. Changing
that URL changes the artwork revision. Only fetch a missing cover through
[ADR-0011](./0011-offline-mode.md). Share in-flight work and decode a single
thumbnail up to 512 pixels on its longest side off the main actor.

Keep ordinary thumbnails in Caches. Once audio is verified under
[ADR-0006](./0006-media-manifest.md), retain its thumbnail in a dedicated
backup-excluded Application Support folder. Derive ownership from ready
downloads with surviving manual or trip pins under [ADR-0014](./0014-trip-pins.md).
Rebuild it on launch and release unneeded thumbnails after the last reference
or a revision change. Thumbnail cleanup must never touch audio.

Publish artwork only for the confirmed selection under
[ADR-0013](./0013-confirmed-playback.md). Use a local placeholder when absent
or unreadable. Playback, readiness and queue changes proceed independently.

## Alternatives considered

A URL-only cache cannot distinguish shows that share an image. Per-list
copies waste space and require separate recovery when an edit is interrupted.
Keeping original publisher images increases decode cost and storage.

## Consequences

No graph migration is needed. Ignore older disposable files with no revision.
An in-place publisher change at the same URL may stay invisible until
eviction or a catalog correction. Missing thumbnails can be recovered online.
Verify a strict cold launch after cache eviction, overlapping playlist edits,
corrupt files, and a late completion during rapid track changes. Trace requests
and inspect locked playback on a physical device.
