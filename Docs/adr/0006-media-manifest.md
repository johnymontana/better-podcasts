---
type: adr
area: offline
date: 2026-12-14
name: 0006-media-manifest
status: proposed
tags:
  - downloads
  - persistence
  - relate
title: Verify one local audio revision per episode before publishing readiness
REFERENCES:
  - "[[adr/0003-on-device-library]]"
  - "[[adr/0004-library-migration]]"
---

# 0006: Verify one local audio revision per episode before publishing readiness

## Context

A background transfer can finish during suspension or between library saves.
Restoring a backup can bring back download metadata without the audio. A
publisher can also replace audio at the same URL without changing its duration.
Playback and transcript alignment need evidence of which bytes are present.

## Decision

Extend [ADR-0003](./0003-on-device-library.md) with an optional manifest on the
existing episode. Downloads owns the manifest and updates the compatibility
flag in the same Relate transaction under the field ownership rules in
[ADR-0004](./0004-library-migration.md). Preserve history, ordering and publisher
metadata. Adopt verified pre-manifest files as manual downloads. A manual pin
and pins for individual lists share one file and one transfer. Remove the file
only when the last pin goes away.

Record pending intent and the system task identifier before allowing a transfer
to run. Keep byte counts and a retry reason for failed or missing audio.
Reconnect the existing session independently of permission to start or resume.
Keep temporary and final audio under the same private backup-excluded directory.
During the delegate callback check the response and length and take ownership
of the temporary file. Off the UI thread verify audio and compute SHA-256 over
the file bytes. Atomically rename the verified file, then commit readiness.
Use the digest as the local audio revision for alignment and resumable work.

On launch and at the end of background delivery, reconcile tasks, staged files,
final files and the graph before publishing availability. Recover a completed
move by validating the final file. Retry verification of an interrupted stage
only for its owning transfer. Ignore late or duplicate results. Treat missing
audio as unavailable and preserve inaccessible files for a later check.
Check the file again at use. No listening or audio data leaves the device
for verification.

## Alternatives considered

Using only a filename or a Boolean would accept restored metadata, stale files
and HTTP error pages. URL and duration comparisons miss edits to the audio.
A file move and a graph transaction cannot commit together.

## Consequences

Decoding and hashing cost battery and I/O. Reuse verification for an unchanged
local file and stream large files through bounded buffers. Exercise interruption
on either side of the move, restore without files, late callbacks, low storage
and protected files. Confirm suspended transfers and delivery on hardware.
