---
type: adr
area: offline
date: 2026-12-14
name: 0023-publisher-transcripts
status: accepted
tags:
  - downloads
  - feeds
  - persistence
  - relate
  - transcripts
title: Retain one publisher transcript independently of the audio revision
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0006-media-manifest]]"
  - "[[adr/0008-feed-refresh]]"
  - "[[adr/0011-offline-mode]]"
---

# 0023: Retain one publisher transcript independently of the audio revision

## Context

Text may be the only part of an episode a listener takes on a trip. A new
feed, failed transfer or removed download must leave that text readable.
A publisher can insert ads without changing the enclosure or running time.

## Decision

Extend [ADR-0003](./0003-on-device-library.md) with optional episode metadata.
Keep publisher alternatives and chapter references under the feed writer in
[ADR-0008](./0008-feed-refresh.md). Save text only at the listener's request
through [ADR-0011](./0011-offline-mode.md). Prefer WebVTT or SubRip in the
selected language, then plain text. Accept at most 2 MiB of UTF-8 per file.
Reject invalid or incomplete replacements. Never log document contents.

Stage validated source bytes in a private, backup-excluded directory under
Application Support. Install each new revision atomically at a fresh UUID.
Then commit its UUID, publisher URL, type, language, SHA-256 and any timing
evidence together on the episode in Relate. Mark the episode as interacted
so refresh retains it. Keep one revision until explicit replacement or
confirmed deletion, independently of audio, saved flags and list membership.
Release the old file only after committing the pointer change. On reopen
remove unreferenced files. Verify the referenced bytes again on read and
offer recovery for a missing or damaged file.

Require independent evidence pairing a specific timed document digest with
the exact [ADR-0006](./0006-media-manifest.md) audio digest. Only the reviewed
test pair has such evidence initially. A publisher label, episode ID, speaker,
URL, duration or a coincident download proves no synchronization. Check the
pair against verified local media at use. Unverified or changed media and
plain text allow reading only.

## Alternatives considered

Embedding the full text in the live graph increases memory with every save.
Overwriting a fixed path can lose a working copy between file and graph writes.
Trusting a download made at the same time misses personalized ad insertions.

## Consequences

Existing libraries start without text. No episode key or listening field
changes. A replacement needs temporary space for both files. Check offline
relaunch, deletion, failed and interrupted saves, and an audio replacement
at the same URL and duration. Preserve playback when cleanup fails.
