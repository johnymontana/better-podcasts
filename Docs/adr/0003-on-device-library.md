---
type: adr
area: library
date: 2026-12-14
name: 0003-on-device-library
status: accepted
tags:
  - downloads
  - persistence
  - relate
title: Persist the listening library in Relate and store audio in files
REFERENCES:
  - "[[adr/0002-discussion-catalog]]"
---

# 0003: Persist the listening library in Relate and store audio in files

## Context

An episode may appear in several playlists, in the queue and in listening
history. The same progress and download state should follow it everywhere.
The library must survive a relaunch, including when the phone is offline.

## Decision

Use the native Relate Swift package for a local graph in Application Support.
Use the stable show identifiers from
[ADR-0002](./0002-discussion-catalog.md) to associate episodes with shows.
Store listening state once per episode and ordering on playlist membership.
Treat the queue as a reserved playlist. Commit related library changes
together.

Keep downloaded audio in the filesystem. Use the episode identity to
reconcile the library's download flag with local media.

## Alternatives considered

- Separate serialized lists duplicate episode state and require coordinating
  multiple writes when a listener edits the queue.
- Storing audio in the live graph would make memory use grow with the
  size of the download collection.

## Consequences

Playback and library edits can use local state without an account.
Changing identifiers requires a migration that preserves relationships
and file associations. A file transfer and a graph transaction can fail
independently, so recovery must tolerate a missing or incomplete file.
